import CryptoKit
import Foundation
import XCTest
@testable import DaySpool

final class SyncTests: XCTestCase {
    func testSyncCryptoKeyRoundTripAndAADAuthentication() throws {
        let key = SyncCrypto.generateKey()
        let encoded = SyncCrypto.encodeKey(key)
        XCTAssertTrue(encoded.hasPrefix("dskey1:"))

        let decoded = try SyncCrypto.decodeKey("  \(encoded)\n")
        XCTAssertEqual(SyncCrypto.fingerprint(for: key), SyncCrypto.fingerprint(for: decoded))
        XCTAssertThrowsError(try SyncCrypto.decodeKey("invalid-key")) { error in
            XCTAssertEqual(error as? SyncError, .invalidKeyFormat)
        }

        let plaintext = Data("sensitive dayspool payload".utf8)
        let aad = Data("dayspool.sync.v1|mac-a|000001-abcd1234.dschunk.enc".utf8)
        let ciphertext = try SyncCrypto.encrypt(plaintext, key: key, aad: aad)
        XCTAssertNotEqual(ciphertext, plaintext)
        XCTAssertEqual(try SyncCrypto.decrypt(ciphertext, key: decoded, aad: aad), plaintext)

        // Swapping filename / device AAD or using another key must fail authentication.
        let wrongAAD = Data("dayspool.sync.v1|mac-b|000001-abcd1234.dschunk.enc".utf8)
        XCTAssertThrowsError(try SyncCrypto.decrypt(ciphertext, key: decoded, aad: wrongAAD)) { error in
            XCTAssertEqual(error as? SyncError, .keyMismatchOrCorrupted)
        }
        let wrongKey = SyncCrypto.generateKey()
        XCTAssertThrowsError(try SyncCrypto.decrypt(ciphertext, key: wrongKey, aad: aad)) { error in
            XCTAssertEqual(error as? SyncError, .keyMismatchOrCorrupted)
        }
    }

    func testTwoDevicesSyncEncryptedChunksRedactSecretsAndPropagateUpdates() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dayspool-sync-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeA = try JournalStore(path: ":memory:", deviceID: "mac-a", deviceName: "MacBook Pro")
        let storeB = try JournalStore(path: ":memory:", deviceID: "mac-b", deviceName: "Mac mini")
        let key = SyncCrypto.generateKey()
        let config = SyncConfig(folderURL: root, includeTextAndOCR: true, includeReports: true, key: key)

        let t0 = Date(timeIntervalSince1970: 1_765_000_000)
        let activity = JournalEvent(
            id: "act-1", kind: .activity, start: t0, end: t0.addingTimeInterval(60),
            bundleID: "com.apple.dt.Xcode", appName: "Xcode", window: "DaySpool.xcodeproj"
        )
        let edit = JournalEvent(
            id: "edit-1", kind: .edit, start: t0.addingTimeInterval(10),
            bundleID: "com.apple.dt.Xcode", appName: "Xcode", window: "DaySpool.xcodeproj",
            body: "Hello from MacBook\nAuthorization: Bearer super-secret-token-999",
            sessionID: activity.id
        )
        let ocrStruct = StructuredOCR(
            header: ["Xcode"],
            sidebar: ["SyncEngine.swift"],
            main: ["Working on E2EE sync", "sk-1234567890abcdef"]
        )
        let ocr = JournalEvent(
            id: "ocr-1", kind: .ocr, start: t0.addingTimeInterval(20),
            bundleID: "com.apple.dt.Xcode", appName: "Xcode", window: "DaySpool.xcodeproj",
            body: ocrStruct.searchableBody, sessionID: activity.id, meta: ocrStruct.encodedJSON()
        )
        let fileEvent = FileChange(
            action: .modified,
            path: "/Users/test/secret.swift",
            firstSeen: t0.addingTimeInterval(25),
            lastSeen: t0.addingTimeInterval(25),
            notifications: 1
        ).journalEvent
        try storeA.insertBatch([activity, edit, ocr, fileEvent])

        let period = ReportPeriod(kind: .hour, start: t0, end: t0.addingTimeInterval(3600))
        try storeA.enqueue(period)
        try storeA.save(.init(items: [.init(project: "DaySpool", update: "Built E2EE sync", status: .completed, evidenceIDs: [activity.id])]), for: period)

        // Export from Mac A
        let resA = try SyncEngine.sync(store: storeA, config: config)
        XCTAssertEqual(resA.exportedEvents, 3) // activity + edit + ocr (file excluded)
        XCTAssertEqual(resA.exportedReports, 1)

        // Verify on-disk chunk is encrypted ciphertext (no plaintext leakage)
        let chunksDirA = root.appendingPathComponent("devices/mac-a/chunks", isDirectory: true)
        let chunkFiles = try FileManager.default.contentsOfDirectory(at: chunksDirA, includingPropertiesForKeys: nil)
        XCTAssertEqual(chunkFiles.count, 1)
        let rawBytes = try Data(contentsOf: chunkFiles[0])
        XCTAssertNil(rawBytes.range(of: Data("Hello from MacBook".utf8)))
        XCTAssertNil(rawBytes.range(of: Data("super-secret-token-999".utf8)))
        XCTAssertNil(rawBytes.range(of: Data("DaySpool.xcodeproj".utf8)))

        // Import on Mac B
        let resB = try SyncEngine.sync(store: storeB, config: config)
        XCTAssertEqual(resB.importedEvents, 3)
        XCTAssertEqual(resB.importedReports, 1)
        XCTAssertEqual(resB.exportedEvents, 0) // Mac B must not re-export Mac A's events
        XCTAssertEqual(resB.peers.count, 2)
        XCTAssertTrue(resB.peers.allSatisfy(\.keyMatches))

        // Verify file event was excluded and secrets were redacted
        XCTAssertNil(try storeB.event(id: fileEvent.id))
        let syncedActivity = try XCTUnwrap(storeB.event(id: "act-1"))
        XCTAssertEqual(syncedActivity.deviceID, "mac-a")
        XCTAssertEqual(syncedActivity.deviceName, "MacBook Pro")

        let syncedEdit = try XCTUnwrap(storeB.event(id: "edit-1"))
        XCTAssertTrue(syncedEdit.body.contains("Hello from MacBook"))
        XCTAssertFalse(syncedEdit.body.contains("super-secret-token-999"))
        XCTAssertTrue(syncedEdit.body.contains("[redacted credential line]"))

        let syncedOCR = try XCTUnwrap(storeB.event(id: "ocr-1"))
        let decodedOCR = try XCTUnwrap(syncedOCR.structuredOCR)
        XCTAssertEqual(decodedOCR.main.first, "Working on E2EE sync")
        XCTAssertFalse(decodedOCR.main.joined(separator: "\n").contains("sk-1234567890abcdef"))

        let syncedReports = try storeB.reports(kind: .hour)
        XCTAssertEqual(syncedReports.first?.content?.items.first?.update, "Built E2EE sync")

        // Extending session & updating edit body on Mac A propagates to Mac B
        let extendedEnd = t0.addingTimeInterval(300)
        try storeA.extend("act-1", to: extendedEnd)
        try storeA.updateEventBody("edit-1", body: "Updated full sentence", end: extendedEnd)

        let resA2 = try SyncEngine.sync(store: storeA, config: config)
        XCTAssertEqual(resA2.exportedEvents, 2)

        let resB2 = try SyncEngine.sync(store: storeB, config: config)
        XCTAssertEqual(resB2.importedEvents, 2)
        XCTAssertEqual(try storeB.event(id: "act-1")?.end.timeIntervalSince1970 ?? 0, extendedEnd.timeIntervalSince1970, accuracy: 0.5)
        XCTAssertEqual(try storeB.event(id: "edit-1")?.body, "Updated full sentence")
    }

    func testSyncPropagatesDeletionsViaTombstonesAndPreventsResurrection() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dayspool-tombstone-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeA = try JournalStore(path: ":memory:", deviceID: "mac-a", deviceName: "Mac A")
        let storeB = try JournalStore(path: ":memory:", deviceID: "mac-b", deviceName: "Mac B")
        let key = SyncCrypto.generateKey()
        let config = SyncConfig(folderURL: root, includeTextAndOCR: true, includeReports: false, key: key)

        let t0 = Date(timeIntervalSince1970: 1_765_010_000)
        let session = JournalEvent(id: "s-del", kind: .activity, start: t0, end: t0.addingTimeInterval(30),
                                   bundleID: "com.apple.Safari", appName: "Safari", window: "Private Page")
        let edit = JournalEvent(id: "e-del", kind: .edit, start: t0.addingTimeInterval(5),
                                bundleID: "com.apple.Safari", appName: "Safari", body: "secret note", sessionID: session.id)
        try storeA.insertBatch([session, edit])

        _ = try SyncEngine.sync(store: storeA, config: config)
        _ = try SyncEngine.sync(store: storeB, config: config)
        XCTAssertNotNil(try storeB.event(id: "s-del"))
        XCTAssertNotNil(try storeB.event(id: "e-del"))

        // Delete on Mac A -> propagates tombstone to Mac B
        try storeA.remove(session)
        let delExport = try SyncEngine.sync(store: storeA, config: config)
        XCTAssertEqual(delExport.exportedDeletions, 2) // session + cascaded child

        let delImport = try SyncEngine.sync(store: storeB, config: config)
        XCTAssertGreaterThanOrEqual(delImport.importedDeletions, 1)
        XCTAssertNil(try storeB.event(id: "s-del"))
        XCTAssertNil(try storeB.event(id: "e-del"))

        // Re-syncing Mac B must not echo deletions back or resurrect deleted rows
        let followUp = try SyncEngine.sync(store: storeB, config: config)
        XCTAssertEqual(followUp.exportedDeletions, 0)
        XCTAssertNil(try storeB.event(id: "s-del"))
    }

    func testWrongKeySkipsChunksAndRecoversOnceKeyMatches() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dayspool-wrongkey-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeA = try JournalStore(path: ":memory:", deviceID: "mac-a", deviceName: "Mac A")
        let storeB = try JournalStore(path: ":memory:", deviceID: "mac-b", deviceName: "Mac B")
        let keyA = SyncCrypto.generateKey()
        let keyWrong = SyncCrypto.generateKey()

        let ev = JournalEvent(id: "ev-1", kind: .activity, start: Date(timeIntervalSince1970: 1_765_020_000),
                              bundleID: "com.apple.Terminal", appName: "Terminal", window: "zsh")
        try storeA.insert(ev)
        _ = try SyncEngine.sync(store: storeA, config: SyncConfig(folderURL: root, key: keyA))

        // Mac B with wrong key skips the chunk without marking it imported
        let bad = try SyncEngine.sync(store: storeB, config: SyncConfig(folderURL: root, key: keyWrong))
        XCTAssertEqual(bad.importedEvents, 0)
        XCTAssertEqual(bad.skippedMismatchedChunks, 1)
        XCTAssertEqual(bad.peers.first(where: { $0.deviceID == "mac-a" })?.keyMatches, false)

        // Switching Mac B to the matching key recovers the previously skipped chunk
        let good = try SyncEngine.sync(store: storeB, config: SyncConfig(folderURL: root, key: keyA))
        XCTAssertEqual(good.skippedMismatchedChunks, 0)
        XCTAssertEqual(good.importedEvents, 1)
        XCTAssertNotNil(try storeB.event(id: "ev-1"))
    }

    func testActivityOnlyScopeExcludesTextAndOCR() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dayspool-scope-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeA = try JournalStore(path: ":memory:", deviceID: "mac-a", deviceName: "Mac A")
        let storeB = try JournalStore(path: ":memory:", deviceID: "mac-b", deviceName: "Mac B")
        let key = SyncCrypto.generateKey()

        let t0 = Date(timeIntervalSince1970: 1_765_030_000)
        let act = JournalEvent(id: "a1", kind: .activity, start: t0, bundleID: "com.test", appName: "App")
        let edit = JournalEvent(id: "e1", kind: .edit, start: t0.addingTimeInterval(2), bundleID: "com.test", appName: "App", body: "private", sessionID: "a1")
        let ocr = JournalEvent(id: "o1", kind: .ocr, start: t0.addingTimeInterval(4), bundleID: "com.test", appName: "App", body: "screen", sessionID: "a1")
        try storeA.insertBatch([act, edit, ocr])

        let cfg = SyncConfig(folderURL: root, includeTextAndOCR: false, includeReports: false, key: key)
        _ = try SyncEngine.sync(store: storeA, config: cfg)
        let resB = try SyncEngine.sync(store: storeB, config: cfg)
        XCTAssertEqual(resB.importedEvents, 1)
        XCTAssertNotNil(try storeB.event(id: "a1"))
        XCTAssertNil(try storeB.event(id: "e1"))
        XCTAssertNil(try storeB.event(id: "o1"))
    }

    func testRegeneratedReportOverwritesPeerAndDoesNotBounceBack() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dayspool-report-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeA = try JournalStore(path: ":memory:", deviceID: "mac-a", deviceName: "MacBook Pro")
        let storeB = try JournalStore(path: ":memory:", deviceID: "mac-b", deviceName: "Mac mini")
        let key = SyncCrypto.generateKey()
        let config = SyncConfig(folderURL: root, includeTextAndOCR: true, includeReports: true, key: key)

        let start = Date(timeIntervalSince1970: 1_765_100_000)
        let period = ReportPeriod(kind: .day, start: start, end: start.addingTimeInterval(86_400))
        try storeA.enqueue(period)
        try storeA.save(.init(
            items: [.init(project: "DaySpool", update: "Version 1 summary", status: .inProgress, evidenceIDs: ["e1"])],
            headline: "V1 headline"
        ), for: period)

        // Mac A exports v1 -> Mac B imports v1
        let exp1 = try SyncEngine.sync(store: storeA, config: config)
        XCTAssertEqual(exp1.exportedReports, 1)
        let imp1 = try SyncEngine.sync(store: storeB, config: config)
        XCTAssertEqual(imp1.importedReports, 1)
        XCTAssertEqual(imp1.exportedReports, 0)
        XCTAssertEqual(try storeB.reports(kind: .day).first?.content?.headline, "V1 headline")

        // Subsequent sync on Mac B must NEVER bounce Mac A's report back to Mac B's chunks
        let bounceCheck = try SyncEngine.sync(store: storeB, config: config)
        XCTAssertEqual(bounceCheck.exportedReports, 0)

        // Mac A regenerates the same period with v2 content
        Thread.sleep(forTimeInterval: 0.02)
        try storeA.resetReport(period)
        try storeA.save(.init(
            items: [.init(project: "DaySpool", update: "Version 2 richer summary", status: .completed, evidenceIDs: ["e1"])],
            headline: "V2 regenerated headline"
        ), for: period)

        let exp2 = try SyncEngine.sync(store: storeA, config: config)
        XCTAssertEqual(exp2.exportedReports, 1)

        // Mac B overwrites v1 with v2 and still does not re-export it
        let imp2 = try SyncEngine.sync(store: storeB, config: config)
        XCTAssertEqual(imp2.importedReports, 1)
        XCTAssertEqual(imp2.exportedReports, 0)
        let updated = try XCTUnwrap(storeB.reports(kind: .day).first?.content)
        XCTAssertEqual(updated.headline, "V2 regenerated headline")
        XCTAssertEqual(updated.items.first?.update, "Version 2 richer summary")
    }

    func testExportThrottleCompactionAndICloudPlaceholderDetection() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dayspool-compact-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let storeA = try JournalStore(path: ":memory:", deviceID: "mac-a", deviceName: "MacBook Pro")
        let storeB = try JournalStore(path: ":memory:", deviceID: "mac-b", deviceName: "Mac mini")
        let storeC = try JournalStore(path: ":memory:", deviceID: "mac-c", deviceName: "Fresh Mac")
        let key = SyncCrypto.generateKey()

        // 1. Export 3 separate small chunks on Mac A
        let t0 = Date(timeIntervalSince1970: 1_765_200_000)
        try storeA.insert(JournalEvent(id: "a1", kind: .activity, start: t0, end: t0.addingTimeInterval(30),
                                       bundleID: "com.test.app", appName: "TestApp", window: "Doc 1"))
        _ = try SyncEngine.sync(store: storeA, config: SyncConfig(folderURL: root, key: key, compactThreshold: 0))

        // 2. Throttle check: within exportMinInterval (300s), a single routine event is deferred
        try storeA.insert(JournalEvent(id: "a2", kind: .activity, start: t0.addingTimeInterval(40), end: t0.addingTimeInterval(60),
                                       bundleID: "com.test.app", appName: "TestApp", window: "Doc 2"))
        let throttled = try SyncEngine.sync(store: storeA, config: SyncConfig(folderURL: root, key: key, exportMinInterval: 300, compactThreshold: 0))
        XCTAssertEqual(throttled.exportedEvents, 0)

        // Forced export flushes a2 immediately
        let flushed = try SyncEngine.sync(store: storeA, config: SyncConfig(folderURL: root, key: key, exportMinInterval: 0, compactThreshold: 0))
        XCTAssertEqual(flushed.exportedEvents, 1)

        // Delete a2 -> deletions bypass throttle and flush immediately, creating chunk #3
        if let a2 = try storeA.event(id: "a2") { try storeA.remove(a2) }
        let delFlush = try SyncEngine.sync(store: storeA, config: SyncConfig(folderURL: root, key: key, exportMinInterval: 300, compactThreshold: 0))
        XCTAssertEqual(delFlush.exportedDeletions, 1)

        // 3. Compaction merges all 3 old small chunks into 1 compacted chunk and removes the 3 old files
        let compactRes = try SyncEngine.sync(store: storeA, config: SyncConfig(folderURL: root, key: key, compactThreshold: 3, compactMinAge: 0))
        XCTAssertEqual(compactRes.compactedChunks, 3)

        let chunksDirA = root.appendingPathComponent("devices/mac-a/chunks", isDirectory: true)
        let remaining = try FileManager.default.contentsOfDirectory(at: chunksDirA, includingPropertiesForKeys: nil)
        XCTAssertEqual(remaining.count, 1)
        XCTAssertTrue(remaining[0].lastPathComponent.contains("-compact-"))

        // Fresh Mac C importing only the compacted chunk gets a1 and respects deletion of a2
        let impC = try SyncEngine.sync(store: storeC, config: SyncConfig(folderURL: root, key: key))
        XCTAssertEqual(impC.importedEvents, 1)
        XCTAssertNotNil(try storeC.event(id: "a1"))
        XCTAssertNil(try storeC.event(id: "a2"))

        // 4. iCloud evicted placeholder detection
        XCTAssertEqual(
            SyncEngine.iCloudPlaceholderLogicalName(".000005-abcd1234.dschunk.enc.icloud"),
            "000005-abcd1234.dschunk.enc"
        )
        XCTAssertNil(SyncEngine.iCloudPlaceholderLogicalName(".DS_Store"))
        let fakePlaceholder = chunksDirA.appendingPathComponent(".000099-deadbeef.dschunk.enc.icloud")
        try Data().write(to: fakePlaceholder)
        let impB = try SyncEngine.sync(store: storeB, config: SyncConfig(folderURL: root, key: key))
        XCTAssertEqual(impB.downloadingICloudChunks, 1)
        XCTAssertEqual(impB.skippedMismatchedChunks, 0)
    }

    func testTimeAuditConfigSyncsAndMergesAcrossDevices() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dayspool-audit-sync-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let key = SyncCrypto.generateKey()
        let storeA = try JournalStore(path: ":memory:", deviceID: "mac-a", deviceName: "MacBook Pro")
        let storeB = try JournalStore(path: ":memory:", deviceID: "mac-b", deviceName: "Mac mini")

        // Mac A adds a rule + memory
        var cfgA = try storeA.loadTimeAuditConfig()
        cfgA.upsertRule(ClassificationRule(tagID: "side-growth", matchType: .windowContains, pattern: "myyt"))
        cfgA.addMemory("YouTube channel ops belong to Side · Growth")
        try storeA.saveTimeAuditConfig(cfgA)

        // Mac B independently adds a different rule
        var cfgB = try storeB.loadTimeAuditConfig()
        cfgB.upsertRule(ClassificationRule(tagID: "work", matchType: .windowContains, pattern: "TRON"))
        try storeB.saveTimeAuditConfig(cfgB)

        // Sync A -> folder, then B -> folder (B merges A's rule & memory while keeping TRON), then A pulls B
        _ = try SyncEngine.sync(store: storeA, config: SyncConfig(folderURL: root, key: key))
        let resB = try SyncEngine.sync(store: storeB, config: SyncConfig(folderURL: root, key: key))
        XCTAssertTrue(resB.importedAuditConfig)

        let mergedB = try storeB.loadTimeAuditConfig()
        XCTAssertTrue(mergedB.rules.contains { $0.pattern == "myyt" && $0.tagID == "side-growth" })
        XCTAssertTrue(mergedB.rules.contains { $0.pattern == "TRON" && $0.tagID == "work" })
        XCTAssertEqual(mergedB.memories.count, 1)

        // Mac A pulls Mac B's TRON rule
        let resA = try SyncEngine.sync(store: storeA, config: SyncConfig(folderURL: root, key: key))
        XCTAssertTrue(resA.importedAuditConfig)
        let mergedA = try storeA.loadTimeAuditConfig()
        XCTAssertTrue(mergedA.rules.contains { $0.pattern == "TRON" && $0.tagID == "work" })
        XCTAssertTrue(mergedA.rules.contains { $0.pattern == "myyt" && $0.tagID == "side-growth" })

        // Synced summary host & report language LWW handoff across Macs
        var hostUpdate = mergedA
        hostUpdate.summaryHostDeviceID = "mac-b"
        hostUpdate.summaryHostUpdatedAt = Date(timeIntervalSince1970: 1_800_000_010)
        hostUpdate.reportLanguage = "Simplified Chinese"
        hostUpdate.reportLanguageUpdatedAt = Date(timeIntervalSince1970: 1_800_000_010)
        try storeA.saveTimeAuditConfig(hostUpdate)

        _ = try SyncEngine.sync(store: storeA, config: SyncConfig(folderURL: root, key: key))
        let resB2 = try SyncEngine.sync(store: storeB, config: SyncConfig(folderURL: root, key: key))
        XCTAssertTrue(resB2.importedAuditConfig)
        let syncedB = try storeB.loadTimeAuditConfig()
        XCTAssertEqual(syncedB.summaryHostDeviceID, "mac-b")
        XCTAssertEqual(syncedB.reportLanguage, "Simplified Chinese")
    }

    func testDeviceManifestAdvertisesAutoReportsPeerStatus() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("dayspool-peer-reports-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let key = SyncCrypto.generateKey()
        let storeMini = try JournalStore(path: ":memory:", deviceID: "home-mini", deviceName: "Mac mini")
        let storeMBP = try JournalStore(path: ":memory:", deviceID: "macbook", deviceName: "MacBook Pro")

        _ = try SyncEngine.sync(
            store: storeMini,
            config: SyncConfig(folderURL: root, key: key, autoReportsEnabled: true, reportProviderLabel: "Codex CLI")
        )
        let mbpSync = try SyncEngine.sync(
            store: storeMBP,
            config: SyncConfig(folderURL: root, key: key, autoReportsEnabled: false)
        )
        let miniPeer = try XCTUnwrap(mbpSync.peers.first { $0.deviceID == "home-mini" })
        XCTAssertTrue(miniPeer.autoReportsEnabled)
        XCTAssertEqual(miniPeer.reportProviderLabel, "Codex CLI")

        let selfPeer = try XCTUnwrap(mbpSync.peers.first { $0.deviceID == "macbook" })
        XCTAssertFalse(selfPeer.autoReportsEnabled)
        XCTAssertNil(selfPeer.reportProviderLabel)

        // Turning off on Mac mini updates manifest cleanly
        _ = try SyncEngine.sync(
            store: storeMini,
            config: SyncConfig(folderURL: root, key: key, autoReportsEnabled: false)
        )
        let peersAfter = SyncEngine.discoverPeers(in: root, localDeviceID: "macbook", key: key)
        XCTAssertEqual(peersAfter.first { $0.deviceID == "home-mini" }?.autoReportsEnabled, false)
    }
}
