import CryptoKit
import Foundation
import Security

enum SyncDeviceIdentity {
    private static let idKey = "syncDeviceID"
    private static let nameKey = "syncDeviceName"

    static func currentDeviceID(defaults: UserDefaults = .standard) -> String {
        if let existing = defaults.string(forKey: idKey), !existing.isEmpty {
            return existing
        }
        let generated = UUID().uuidString.lowercased()
        defaults.set(generated, forKey: idKey)
        return generated
    }

    static func currentDeviceName(defaults: UserDefaults = .standard) -> String {
        if let custom = defaults.string(forKey: nameKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        let host = Host.current().localizedName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return host.isEmpty ? "This Mac" : host
    }

    static func setDeviceName(_ name: String, defaults: UserDefaults = .standard) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            defaults.removeObject(forKey: nameKey)
        } else {
            defaults.set(trimmed, forKey: nameKey)
        }
    }
}

enum SyncError: LocalizedError, Equatable {
    case folderUnavailable(String)
    case missingKey
    case invalidKeyFormat
    case keyMismatchOrCorrupted
    case keychainFailure(Int32)
    case compressionFailed

    var errorDescription: String? {
        switch self {
        case .folderUnavailable(let path):
            "Sync folder is unavailable or not writable: \(path)"
        case .missingKey:
            "Generate or import a Sync Key before enabling sync."
        case .invalidKeyFormat:
            "Invalid Sync Key format. Expected a key starting with \"dskey1:\"."
        case .keyMismatchOrCorrupted:
            "Could not decrypt one or more remote sync chunks. Verify that all Macs use the same Sync Key."
        case .keychainFailure(let status):
            "macOS Keychain operation failed (status \(status))."
        case .compressionFailed:
            "Could not compress or decompress sync chunk payload."
        }
    }
}

enum SyncCrypto {
    static let keyPrefix = "dskey1:"

    static func generateKey() -> SymmetricKey {
        SymmetricKey(size: .bits256)
    }

    static func encodeKey(_ key: SymmetricKey) -> String {
        let raw = key.withUnsafeBytes { Data($0) }
        let b64 = raw.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        return keyPrefix + b64
    }

    static func decodeKey(_ string: String) throws -> SymmetricKey {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(keyPrefix) else { throw SyncError.invalidKeyFormat }
        var body = String(trimmed.dropFirst(keyPrefix.count))
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = body.count % 4
        if remainder != 0 {
            body += String(repeating: "=", count: 4 - remainder)
        }
        guard let raw = Data(base64Encoded: body), raw.count == 32 else {
            throw SyncError.invalidKeyFormat
        }
        return SymmetricKey(data: raw)
    }

    static func fingerprint(for key: SymmetricKey) -> String {
        let raw = key.withUnsafeBytes { Data($0) }
        let digest = SHA256.hash(data: raw)
        let bytes = Array(digest.prefix(6))
        return stride(from: 0, to: bytes.count, by: 2)
            .map { String(format: "%02X%02X", bytes[$0], bytes[$0 + 1]) }
            .joined(separator: "·")
    }

    static func encrypt(_ plaintext: Data, key: SymmetricKey, aad: Data) throws -> Data {
        let sealed = try ChaChaPoly.seal(plaintext, using: key, authenticating: aad)
        return sealed.combined
    }

    static func decrypt(_ combined: Data, key: SymmetricKey, aad: Data) throws -> Data {
        do {
            let box = try ChaChaPoly.SealedBox(combined: combined)
            return try ChaChaPoly.open(box, using: key, authenticating: aad)
        } catch {
            throw SyncError.keyMismatchOrCorrupted
        }
    }

    static func compress(_ data: Data) throws -> Data {
        do {
            return try (data as NSData).compressed(using: .lzfse) as Data
        } catch {
            throw SyncError.compressionFailed
        }
    }

    static func decompress(_ data: Data) throws -> Data {
        do {
            return try (data as NSData).decompressed(using: .lzfse) as Data
        } catch {
            throw SyncError.compressionFailed
        }
    }
}

enum SyncKeyStore {
    private static let service = "com.willsuo.dayspool.sync"
    private static let account = "master-key-v1"

    static func loadKey() -> SymmetricKey? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data, data.count == 32 else {
            return nil
        }
        return SymmetricKey(data: data)
    }

    static func saveKey(_ key: SymmetricKey) throws {
        let data = key.withUnsafeBytes { Data($0) }
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let update: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, update as CFDictionary)
        if updateStatus == errSecSuccess { return }
        if updateStatus != errSecItemNotFound {
            throw SyncError.keychainFailure(updateStatus)
        }
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        addQuery[kSecAttrLabel as String] = "DaySpool Sync Key"
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw SyncError.keychainFailure(addStatus)
        }
    }

    static func deleteKey() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

struct SyncConfig: Sendable {
    let folderURL: URL
    let includeTextAndOCR: Bool
    let includeReports: Bool
    let key: SymmetricKey
    let maxChunksPerPass: Int

    init(folderURL: URL, includeTextAndOCR: Bool = true, includeReports: Bool = true,
         key: SymmetricKey, maxChunksPerPass: Int = 20) {
        self.folderURL = folderURL
        self.includeTextAndOCR = includeTextAndOCR
        self.includeReports = includeReports
        self.key = key
        self.maxChunksPerPass = maxChunksPerPass
    }
}

struct SyncPeerInfo: Identifiable, Equatable, Sendable {
    let deviceID: String
    let deviceName: String
    let keyFingerprint: String
    let updatedAt: Date
    let isCurrentDevice: Bool
    let keyMatches: Bool

    var id: String { deviceID }
}

struct SyncResult: Equatable, Sendable {
    let exportedEvents: Int
    let exportedDeletions: Int
    let exportedReports: Int
    let importedEvents: Int
    let importedDeletions: Int
    let importedReports: Int
    let skippedMismatchedChunks: Int
    let peers: [SyncPeerInfo]
    let syncedAt: Date

    var hadLocalChanges: Bool {
        importedEvents > 0 || importedDeletions > 0 || importedReports > 0
    }
}

enum SyncEngine {
    private struct DeviceManifest: Codable {
        let version: Int
        let deviceID: String
        let deviceName: String
        let keyFingerprint: String
        let updatedAt: Date
    }

    private struct SyncEventRecord: Codable {
        let id: String
        let kind: EventKind
        let start: Date
        let end: Date
        let bundleID: String
        let appName: String
        let window: String
        let body: String
        let sessionID: String?
        let meta: String?
        let deviceID: String
        let deviceName: String
    }

    private struct SyncReportRecord: Codable {
        let id: String
        let kind: ReportKind
        let start: Date
        let end: Date
        let isManual: Bool
        let content: ReportContent
    }

    private struct SyncChunkPayload: Codable {
        let version: Int
        let deviceID: String
        let deviceName: String
        let seq: Int
        let createdAt: Date
        let events: [SyncEventRecord]
        let deletedEventIDs: [String]
        let reports: [SyncReportRecord]
    }

    private static let chunkSuffix = ".dschunk.enc"
    private static let eventsPerChunk = 400

    static func sync(store: JournalStore, config: SyncConfig) throws -> SyncResult {
        let fm = FileManager.default
        let rootURL = config.folderURL
        var isDir: ObjCBool = false
        if !fm.fileExists(atPath: rootURL.path, isDirectory: &isDir) || !isDir.boolValue || !fm.isWritableFile(atPath: rootURL.path) {
            throw SyncError.folderUnavailable(rootURL.path)
        }

        let devicesRoot = rootURL.appendingPathComponent("devices", isDirectory: true)
        let ownDeviceDir = devicesRoot.appendingPathComponent(store.localDeviceID, isDirectory: true)
        let ownChunksDir = ownDeviceDir.appendingPathComponent("chunks", isDirectory: true)
        try fm.createDirectory(at: ownChunksDir, withIntermediateDirectories: true)

        let now = Date()
        let keyFingerprint = SyncCrypto.fingerprint(for: config.key)

        // Write/refresh own public device manifest (non-secret metadata + key fingerprint)
        let manifest = DeviceManifest(
            version: 1,
            deviceID: store.localDeviceID,
            deviceName: store.localDeviceName,
            keyFingerprint: keyFingerprint,
            updatedAt: now
        )
        let manifestEncoder = JSONEncoder()
        manifestEncoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        manifestEncoder.dateEncodingStrategy = .iso8601
        let manifestData = try manifestEncoder.encode(manifest)
        let manifestURL = ownDeviceDir.appendingPathComponent("device.json")
        try manifestData.write(to: manifestURL, options: .atomic)

        // 1. Export local delta chunks
        let exported = try exportLocalDeltas(store: store, config: config, chunksDir: ownChunksDir, now: now)

        // 2. Discover peers & import remote encrypted chunks
        let imported = try importRemoteChunks(
            store: store,
            config: config,
            devicesRoot: devicesRoot,
            localKeyFingerprint: keyFingerprint,
            now: now
        )

        return SyncResult(
            exportedEvents: exported.events,
            exportedDeletions: exported.deletions,
            exportedReports: exported.reports,
            importedEvents: imported.events,
            importedDeletions: imported.deletions,
            importedReports: imported.reports,
            skippedMismatchedChunks: imported.mismatchedChunks,
            peers: imported.peers,
            syncedAt: now
        )
    }

    static func discoverPeers(in folderURL: URL, localDeviceID: String, key: SymmetricKey?) -> [SyncPeerInfo] {
        let fm = FileManager.default
        let devicesRoot = folderURL.appendingPathComponent("devices", isDirectory: true)
        guard let entries = try? fm.contentsOfDirectory(
            at: devicesRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else { return [] }

        let localFP = key.map { SyncCrypto.fingerprint(for: $0) }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        return entries.compactMap { dir -> SyncPeerInfo? in
            let manifestURL = dir.appendingPathComponent("device.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? decoder.decode(DeviceManifest.self, from: data) else {
                return nil
            }
            return SyncPeerInfo(
                deviceID: manifest.deviceID,
                deviceName: manifest.deviceName,
                keyFingerprint: manifest.keyFingerprint,
                updatedAt: manifest.updatedAt,
                isCurrentDevice: manifest.deviceID == localDeviceID,
                keyMatches: localFP == nil ? true : manifest.keyFingerprint == localFP
            )
        }.sorted { lhs, rhs in
            if lhs.isCurrentDevice != rhs.isCurrentDevice { return lhs.isCurrentDevice }
            return lhs.updatedAt > rhs.updatedAt
        }
    }

    // MARK: - Export

    private static func exportLocalDeltas(
        store: JournalStore,
        config: SyncConfig,
        chunksDir: URL,
        now: Date
    ) throws -> (events: Int, deletions: Int, reports: Int) {
        var allowedKinds: Set<EventKind> = [.activity]
        if config.includeTextAndOCR {
            allowedKinds.insert(.edit)
            allowedKinds.insert(.ocr)
        }

        var seq = Int(try store.syncState(forKey: "local_seq") ?? "0") ?? 0
        var lastEventTS = Double(try store.syncState(forKey: "last_export_event_ts") ?? "0") ?? 0
        var lastTombstoneTS = Double(try store.syncState(forKey: "last_export_tombstone_ts") ?? "0") ?? 0
        var exportedReports = decodeReportCursor(try store.syncState(forKey: "exported_report_ids"))

        var totalEvents = 0
        var totalDeletions = 0
        var totalReports = 0

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        for _ in 0..<config.maxChunksPerPass {
            let eventRows = try store.localEventsForSync(
                updatedAfter: Date(timeIntervalSince1970: lastEventTS),
                kinds: allowedKinds,
                limit: eventsPerChunk
            )
            let tombstones = try store.localTombstonesForSync(
                deletedAfter: Date(timeIntervalSince1970: lastTombstoneTS),
                limit: 500
            )
            let pendingReports: [StoredReport]
            if config.includeReports {
                let allReady = try store.readyReportsForSync()
                pendingReports = allReady.filter { !exportedReports.contains($0.period.id) }
            } else {
                pendingReports = []
            }

            if eventRows.isEmpty && tombstones.isEmpty && pendingReports.isEmpty {
                break
            }

            // Ensure child edit/OCR events bring along their parent activity if not already in the batch
            var batchByID: [String: JournalEvent] = [:]
            for row in eventRows {
                batchByID[row.event.id] = row.event
            }
            for row in eventRows {
                if let sid = row.event.sessionID, batchByID[sid] == nil,
                   let parent = try store.event(id: sid),
                   parent.kind == .activity {
                    batchByID[parent.id] = parent
                }
            }

            let sanitizedEvents = batchByID.values
                .sorted { lhs, rhs in
                    if lhs.kind == .activity && rhs.kind != .activity { return true }
                    if lhs.kind != .activity && rhs.kind == .activity { return false }
                    return lhs.start < rhs.start
                }
                .map { sanitizeEvent($0, store: store) }

            let reportRecords: [SyncReportRecord] = pendingReports.compactMap { report in
                guard let content = report.content else { return nil }
                return SyncReportRecord(
                    id: report.period.id,
                    kind: report.period.kind,
                    start: report.period.start,
                    end: report.period.end,
                    isManual: report.period.isManual,
                    content: content
                )
            }

            let nextSeq = seq + 1
            let chunkID = String(UUID().uuidString.prefix(8)).lowercased()
            let chunkName = String(format: "%06d-%@%@", nextSeq, chunkID, chunkSuffix)

            let payload = SyncChunkPayload(
                version: 1,
                deviceID: store.localDeviceID,
                deviceName: store.localDeviceName,
                seq: nextSeq,
                createdAt: now,
                events: sanitizedEvents,
                deletedEventIDs: tombstones.map(\.eventID),
                reports: reportRecords
            )

            let rawJSON = try encoder.encode(payload)
            let compressed = try SyncCrypto.compress(rawJSON)
            let aad = chunkAAD(deviceID: store.localDeviceID, chunkName: chunkName)
            let encrypted = try SyncCrypto.encrypt(compressed, key: config.key, aad: aad)

            let chunkURL = chunksDir.appendingPathComponent(chunkName)
            try encrypted.write(to: chunkURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: chunkURL.path)

            // Commit cursors only after durable atomic file write
            seq = nextSeq
            try store.setSyncState(String(seq), forKey: "local_seq")
            if let maxEventTS = eventRows.map(\.updatedAt.timeIntervalSince1970).max() {
                lastEventTS = max(lastEventTS, maxEventTS)
                try store.setSyncState(String(lastEventTS), forKey: "last_export_event_ts")
            }
            if let maxTombTS = tombstones.map(\.deletedAt.timeIntervalSince1970).max() {
                lastTombstoneTS = max(lastTombstoneTS, maxTombTS)
                try store.setSyncState(String(lastTombstoneTS), forKey: "last_export_tombstone_ts")
            }
            if !reportRecords.isEmpty {
                for r in reportRecords { exportedReports.insert(r.id) }
                try store.setSyncState(encodeReportCursor(exportedReports), forKey: "exported_report_ids")
            }

            totalEvents += eventRows.count
            totalDeletions += tombstones.count
            totalReports += reportRecords.count

            // Stop early if there was no full event page left to drain
            if eventRows.count < eventsPerChunk && tombstones.count < 500 {
                break
            }
        }

        return (totalEvents, totalDeletions, totalReports)
    }

    // MARK: - Import

    private static func importRemoteChunks(
        store: JournalStore,
        config: SyncConfig,
        devicesRoot: URL,
        localKeyFingerprint: String,
        now: Date
    ) throws -> (events: Int, deletions: Int, reports: Int, mismatchedChunks: Int, peers: [SyncPeerInfo]) {
        let fm = FileManager.default
        let deviceDirs = (try? fm.contentsOfDirectory(
            at: devicesRoot,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        )) ?? []

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var peers: [SyncPeerInfo] = []
        var totalEvents = 0
        var totalDeletions = 0
        var totalReports = 0
        var mismatchedChunks = 0

        for deviceDir in deviceDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: deviceDir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let remoteDeviceID = deviceDir.lastPathComponent

            let manifestURL = deviceDir.appendingPathComponent("device.json")
            if let manifestData = try? Data(contentsOf: manifestURL),
               let manifest = try? decoder.decode(DeviceManifest.self, from: manifestData) {
                peers.append(SyncPeerInfo(
                    deviceID: manifest.deviceID,
                    deviceName: manifest.deviceName,
                    keyFingerprint: manifest.keyFingerprint,
                    updatedAt: manifest.updatedAt,
                    isCurrentDevice: manifest.deviceID == store.localDeviceID,
                    keyMatches: manifest.keyFingerprint == localKeyFingerprint
                ))
            }

            if remoteDeviceID == store.localDeviceID { continue }

            let chunksDir = deviceDir.appendingPathComponent("chunks", isDirectory: true)
            guard let chunkURLs = try? fm.contentsOfDirectory(
                at: chunksDir,
                includingPropertiesForKeys: nil,
                options: [.skipsHiddenFiles]
            ) else { continue }

            let imported = try store.importedChunkNames(forDeviceID: remoteDeviceID)
            let pending = chunkURLs
                .filter { $0.lastPathComponent.hasSuffix(chunkSuffix) && !imported.contains($0.lastPathComponent) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }

            for chunkURL in pending {
                let chunkName = chunkURL.lastPathComponent
                guard let encrypted = try? Data(contentsOf: chunkURL), !encrypted.isEmpty else { continue }
                let aad = chunkAAD(deviceID: remoteDeviceID, chunkName: chunkName)
                let compressed: Data
                do {
                    compressed = try SyncCrypto.decrypt(encrypted, key: config.key, aad: aad)
                } catch {
                    mismatchedChunks += 1
                    continue
                }
                let rawJSON: Data
                do {
                    rawJSON = try SyncCrypto.decompress(compressed)
                } catch {
                    mismatchedChunks += 1
                    continue
                }
                guard let payload = try? decoder.decode(SyncChunkPayload.self, from: rawJSON),
                      payload.deviceID == remoteDeviceID else {
                    mismatchedChunks += 1
                    continue
                }

                let events = payload.events.map { record in
                    JournalEvent(
                        id: record.id,
                        kind: record.kind,
                        start: record.start,
                        end: record.end,
                        bundleID: record.bundleID,
                        appName: record.appName,
                        window: record.window,
                        body: record.body,
                        sessionID: record.sessionID,
                        meta: record.meta,
                        deviceID: record.deviceID,
                        deviceName: record.deviceName
                    )
                }
                let reports = payload.reports.map { record in
                    StoredReport(
                        period: ReportPeriod(kind: record.kind, start: record.start, end: record.end, isManual: record.isManual),
                        state: .ready,
                        content: record.content,
                        nextAttempt: .distantPast
                    )
                }

                let applied = try store.applyRemoteChunk(
                    deviceID: remoteDeviceID,
                    chunkName: chunkName,
                    events: events,
                    deletedEventIDs: payload.deletedEventIDs,
                    reports: reports,
                    importedAt: now
                )
                totalEvents += applied.eventsApplied
                totalDeletions += applied.deletionsApplied
                totalReports += applied.reportsApplied
            }
        }

        peers.sort { lhs, rhs in
            if lhs.isCurrentDevice != rhs.isCurrentDevice { return lhs.isCurrentDevice }
            return lhs.updatedAt > rhs.updatedAt
        }

        return (totalEvents, totalDeletions, totalReports, mismatchedChunks, peers)
    }

    // MARK: - Helpers

    private static func chunkAAD(deviceID: String, chunkName: String) -> Data {
        Data("dayspool.sync.v1|\(deviceID)|\(chunkName)".utf8)
    }

    private static func sanitizeEvent(_ event: JournalEvent, store: JournalStore) -> SyncEventRecord {
        let redactedWindow = ReportGenerator.redact(event.window)
        let redactedBody = ReportGenerator.redact(event.body)
        let redactedMeta: String?
        if let ocr = event.structuredOCR {
            let cleanOCR = StructuredOCR(
                version: ocr.version,
                header: ocr.header.map(ReportGenerator.redact),
                sidebar: ocr.sidebar.map(ReportGenerator.redact),
                main: ocr.main.map(ReportGenerator.redact),
                secondary: ocr.secondary.map(ReportGenerator.redact)
            )
            redactedMeta = cleanOCR.encodedJSON()
        } else {
            redactedMeta = event.meta.map(ReportGenerator.redact)
        }
        return SyncEventRecord(
            id: event.id,
            kind: event.kind,
            start: event.start,
            end: event.end,
            bundleID: event.bundleID,
            appName: event.appName,
            window: redactedWindow,
            body: redactedBody,
            sessionID: event.sessionID,
            meta: redactedMeta,
            deviceID: event.deviceID ?? store.localDeviceID,
            deviceName: event.deviceName ?? store.localDeviceName
        )
    }

    private static func decodeReportCursor(_ raw: String?) -> Set<String> {
        guard let raw, let data = raw.data(using: .utf8),
              let ids = try? JSONDecoder().decode([String].self, from: data) else {
            return []
        }
        return Set(ids)
    }

    private static func encodeReportCursor(_ ids: Set<String>) -> String {
        guard let data = try? JSONEncoder().encode(ids.sorted()) else { return "[]" }
        return String(decoding: data, as: UTF8.self)
    }
}
