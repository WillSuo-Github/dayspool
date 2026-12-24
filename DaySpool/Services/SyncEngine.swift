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
    /// Minimum seconds between routine incremental exports (0 = export immediately).
    /// Deletions, new/regenerated reports, or large bursts (>= 40 events) bypass this throttle.
    let exportMinInterval: TimeInterval
    /// Compact small old local chunks once their count reaches this threshold (0 = disabled).
    let compactThreshold: Int
    /// Only compact local chunks older than this age so peers have time to finish downloading.
    let compactMinAge: TimeInterval
    /// Whether this Mac currently has automatic AI report generation enabled (advertised in device.json).
    let autoReportsEnabled: Bool
    /// Human-readable active report provider label (e.g. "Codex CLI") when auto reports are enabled.
    let reportProviderLabel: String?

    init(folderURL: URL, includeTextAndOCR: Bool = true, includeReports: Bool = true,
         key: SymmetricKey, maxChunksPerPass: Int = 20,
         exportMinInterval: TimeInterval = 0,
         compactThreshold: Int = 80,
         compactMinAge: TimeInterval = 300,
         autoReportsEnabled: Bool = false,
         reportProviderLabel: String? = nil) {
        self.folderURL = folderURL
        self.includeTextAndOCR = includeTextAndOCR
        self.includeReports = includeReports
        self.key = key
        self.maxChunksPerPass = maxChunksPerPass
        self.exportMinInterval = exportMinInterval
        self.compactThreshold = compactThreshold
        self.compactMinAge = compactMinAge
        self.autoReportsEnabled = autoReportsEnabled
        self.reportProviderLabel = reportProviderLabel
    }
}

struct SyncPeerInfo: Identifiable, Equatable, Sendable {
    let deviceID: String
    let deviceName: String
    let keyFingerprint: String
    let updatedAt: Date
    let isCurrentDevice: Bool
    let keyMatches: Bool
    let autoReportsEnabled: Bool
    let reportProviderLabel: String?

    init(deviceID: String, deviceName: String, keyFingerprint: String, updatedAt: Date,
         isCurrentDevice: Bool, keyMatches: Bool,
         autoReportsEnabled: Bool = false, reportProviderLabel: String? = nil) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.keyFingerprint = keyFingerprint
        self.updatedAt = updatedAt
        self.isCurrentDevice = isCurrentDevice
        self.keyMatches = keyMatches
        self.autoReportsEnabled = autoReportsEnabled
        self.reportProviderLabel = reportProviderLabel
    }

    var id: String { deviceID }
}

struct SyncResult: Equatable, Sendable {
    let exportedEvents: Int
    let exportedDeletions: Int
    let exportedReports: Int
    let importedEvents: Int
    let importedDeletions: Int
    let importedReports: Int
    let importedAuditConfig: Bool
    let skippedMismatchedChunks: Int
    let downloadingICloudChunks: Int
    let compactedChunks: Int
    let peers: [SyncPeerInfo]
    let syncedAt: Date

    init(exportedEvents: Int, exportedDeletions: Int, exportedReports: Int,
         importedEvents: Int, importedDeletions: Int, importedReports: Int,
         importedAuditConfig: Bool = false,
         skippedMismatchedChunks: Int, downloadingICloudChunks: Int, compactedChunks: Int,
         peers: [SyncPeerInfo], syncedAt: Date) {
        self.exportedEvents = exportedEvents
        self.exportedDeletions = exportedDeletions
        self.exportedReports = exportedReports
        self.importedEvents = importedEvents
        self.importedDeletions = importedDeletions
        self.importedReports = importedReports
        self.importedAuditConfig = importedAuditConfig
        self.skippedMismatchedChunks = skippedMismatchedChunks
        self.downloadingICloudChunks = downloadingICloudChunks
        self.compactedChunks = compactedChunks
        self.peers = peers
        self.syncedAt = syncedAt
    }

    var hadLocalChanges: Bool {
        importedEvents > 0 || importedDeletions > 0 || importedReports > 0 || importedAuditConfig
    }
}

enum SyncEngine {
    private struct DeviceManifest: Codable {
        let version: Int
        let deviceID: String
        let deviceName: String
        let keyFingerprint: String
        let updatedAt: Date
        let autoReportsEnabled: Bool?
        let reportProviderLabel: String?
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
        let updatedAt: Date?
        let updatedAtEpoch: Double?
        let originDeviceID: String?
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
        let auditConfig: TimeAuditConfig?

        init(version: Int, deviceID: String, deviceName: String, seq: Int, createdAt: Date,
             events: [SyncEventRecord], deletedEventIDs: [String], reports: [SyncReportRecord],
             auditConfig: TimeAuditConfig? = nil) {
            self.version = version
            self.deviceID = deviceID
            self.deviceName = deviceName
            self.seq = seq
            self.createdAt = createdAt
            self.events = events
            self.deletedEventIDs = deletedEventIDs
            self.reports = reports
            self.auditConfig = auditConfig
        }
    }

    private static let chunkSuffix = ".dschunk.enc"
    private static let eventsPerChunk = 400
    private static let urgentEventFlushThreshold = 40
    private static let compactableChunkMaxBytes = 128 * 1024
    private static let maxChunksPerCompaction = 400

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
            updatedAt: now,
            autoReportsEnabled: config.autoReportsEnabled,
            reportProviderLabel: config.autoReportsEnabled ? config.reportProviderLabel : nil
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

        // 3. Compact old tiny local chunks so iCloud/synced folders never accumulate thousands of micro-files
        let compacted = (try? compactOwnChunksIfNeeded(store: store, config: config, chunksDir: ownChunksDir, now: now)) ?? 0

        return SyncResult(
            exportedEvents: exported.events,
            exportedDeletions: exported.deletions,
            exportedReports: exported.reports,
            importedEvents: imported.events,
            importedDeletions: imported.deletions,
            importedReports: imported.reports,
            importedAuditConfig: imported.importedAuditConfig,
            skippedMismatchedChunks: imported.mismatchedChunks,
            downloadingICloudChunks: imported.downloadingICloudChunks,
            compactedChunks: compacted,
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
            triggerICloudDownloadIfNeeded(for: manifestURL, in: dir)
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
                keyMatches: localFP == nil ? true : manifest.keyFingerprint == localFP,
                autoReportsEnabled: manifest.autoReportsEnabled ?? false,
                reportProviderLabel: manifest.reportProviderLabel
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
        let lastExportWallTS = Double(try store.syncState(forKey: "last_export_wall_ts") ?? "0") ?? 0

        // Load report hash cursor (migrating cleanly from legacy period-ID-only cursor so already-synced
        // legacy reports aren't redundantly re-exported, while regenerated reports ARE re-exported).
        var exportedReportHashes: [String: String]
        if let rawHashes = try store.syncState(forKey: "exported_report_hashes") {
            exportedReportHashes = decodeReportHashCursor(rawHashes)
        } else {
            exportedReportHashes = [:]
            let legacyIDs = decodeReportCursor(try store.syncState(forKey: "exported_report_ids"))
            if !legacyIDs.isEmpty {
                let existingLocal = try store.localReadyReportsForSync()
                for item in existingLocal where legacyIDs.contains(item.report.period.id) {
                    exportedReportHashes[item.report.period.id] = contentHash(item.contentJSON)
                }
                try store.setSyncState(encodeReportHashCursor(exportedReportHashes), forKey: "exported_report_hashes")
            }
        }

        var lastExportedAuditHash = try store.syncState(forKey: "exported_audit_config_hash")
        let localAuditConfig = try store.loadTimeAuditConfig()
        let localAuditHash = localAuditConfig.contentHash()
        let hasCustomAuditData = !localAuditConfig.rules.isEmpty
            || !localAuditConfig.overrides.isEmpty
            || !localAuditConfig.memories.isEmpty
            || !localAuditConfig.dismissedKeys.isEmpty
            || !localAuditConfig.deletedIDs.isEmpty
            || localAuditConfig.tags != ActivityTag.defaults

        var totalEvents = 0
        var totalDeletions = 0
        var totalReports = 0

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601

        for pass in 0..<config.maxChunksPerPass {
            let eventRows = try store.localEventsForSync(
                updatedAfter: Date(timeIntervalSince1970: lastEventTS),
                kinds: allowedKinds,
                limit: eventsPerChunk
            )
            let tombstones = try store.localTombstonesForSync(
                deletedAfter: Date(timeIntervalSince1970: lastTombstoneTS),
                limit: 500
            )
            let pendingReports: [(item: JournalStore.SyncableReport, hash: String)]
            if config.includeReports {
                let localReady = try store.localReadyReportsForSync()
                pendingReports = localReady.compactMap { item in
                    let hash = contentHash(item.contentJSON)
                    return exportedReportHashes[item.report.period.id] == hash ? nil : (item, hash)
                }
            } else {
                pendingReports = []
            }
            let pendingAuditConfig: TimeAuditConfig? = (pass == 0 && hasCustomAuditData && lastExportedAuditHash != localAuditHash)
                ? localAuditConfig : nil

            if eventRows.isEmpty && tombstones.isEmpty && pendingReports.isEmpty && pendingAuditConfig == nil {
                break
            }

            // Throttle routine tiny incremental exports (e.g. live session ticking every minute)
            // while flushing immediately for deletions, reports, audit rule changes, large bursts, or forced syncs.
            if pass == 0 && config.exportMinInterval > 0 {
                let elapsed = now.timeIntervalSince1970 - lastExportWallTS
                let hasUrgent = !tombstones.isEmpty || !pendingReports.isEmpty || pendingAuditConfig != nil || eventRows.count >= urgentEventFlushThreshold
                if !hasUrgent && elapsed < config.exportMinInterval {
                    break
                }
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

            let reportRecords: [SyncReportRecord] = pendingReports.compactMap { entry in
                let report = entry.item.report
                guard let content = report.content else { return nil }
                return SyncReportRecord(
                    id: report.period.id,
                    kind: report.period.kind,
                    start: report.period.start,
                    end: report.period.end,
                    isManual: report.period.isManual,
                    content: content,
                    updatedAt: entry.item.updatedAt,
                    updatedAtEpoch: entry.item.updatedAt.timeIntervalSince1970,
                    originDeviceID: entry.item.originDeviceID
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
                reports: reportRecords,
                auditConfig: pendingAuditConfig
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
            try store.setSyncState(String(now.timeIntervalSince1970), forKey: "last_export_wall_ts")
            if let maxEventTS = eventRows.map(\.updatedAt.timeIntervalSince1970).max() {
                lastEventTS = max(lastEventTS, maxEventTS)
                try store.setSyncState(String(lastEventTS), forKey: "last_export_event_ts")
            }
            if let maxTombTS = tombstones.map(\.deletedAt.timeIntervalSince1970).max() {
                lastTombstoneTS = max(lastTombstoneTS, maxTombTS)
                try store.setSyncState(String(lastTombstoneTS), forKey: "last_export_tombstone_ts")
            }
            if !pendingReports.isEmpty {
                for entry in pendingReports {
                    exportedReportHashes[entry.item.report.period.id] = entry.hash
                }
                try store.setSyncState(encodeReportHashCursor(exportedReportHashes), forKey: "exported_report_hashes")
            }
            if pendingAuditConfig != nil {
                lastExportedAuditHash = localAuditHash
                try store.setSyncState(localAuditHash, forKey: "exported_audit_config_hash")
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

    // MARK: - Compaction

    /// Merges old small local chunks into a single compacted encrypted chunk to prevent
    /// iCloud Drive / synced folders from accumulating thousands of tiny delta files.
    private static func compactOwnChunksIfNeeded(
        store: JournalStore,
        config: SyncConfig,
        chunksDir: URL,
        now: Date
    ) throws -> Int {
        guard config.compactThreshold >= 2 else { return 0 }
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: chunksDir,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return 0 }

        let cutoff = now.addingTimeInterval(-config.compactMinAge)
        let candidates = urls
            .filter { url in
                guard url.lastPathComponent.hasSuffix(chunkSuffix) else { return false }
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let size = values?.fileSize ?? Int.max
                let mtime = values?.contentModificationDate ?? now
                return size < compactableChunkMaxBytes && mtime <= cutoff
            }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }

        guard candidates.count >= config.compactThreshold else { return 0 }
        let batch = Array(candidates.prefix(maxChunksPerCompaction))

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var mergedEvents: [String: SyncEventRecord] = [:]
        var mergedDeletions: Set<String> = []
        var mergedReports: [String: (record: SyncReportRecord, updatedAt: Date)] = [:]
        var mergedAuditConfig: TimeAuditConfig?
        var decodedURLs: [URL] = []

        for url in batch {
            let chunkName = url.lastPathComponent
            guard let encrypted = try? Data(contentsOf: url), !encrypted.isEmpty else { continue }
            let aad = chunkAAD(deviceID: store.localDeviceID, chunkName: chunkName)
            guard let compressed = try? SyncCrypto.decrypt(encrypted, key: config.key, aad: aad),
                  let rawJSON = try? SyncCrypto.decompress(compressed),
                  let payload = try? decoder.decode(SyncChunkPayload.self, from: rawJSON),
                  payload.deviceID == store.localDeviceID else {
                continue
            }

            decodedURLs.append(url)
            for ev in payload.events {
                if let existing = mergedEvents[ev.id] {
                    mergedEvents[ev.id] = SyncEventRecord(
                        id: ev.id,
                        kind: ev.kind,
                        start: min(existing.start, ev.start),
                        end: max(existing.end, ev.end),
                        bundleID: ev.bundleID.isEmpty ? existing.bundleID : ev.bundleID,
                        appName: ev.appName.isEmpty ? existing.appName : ev.appName,
                        window: ev.window.isEmpty ? existing.window : ev.window,
                        body: ev.body.isEmpty ? existing.body : ev.body,
                        sessionID: ev.sessionID ?? existing.sessionID,
                        meta: ev.meta ?? existing.meta,
                        deviceID: ev.deviceID.isEmpty ? existing.deviceID : ev.deviceID,
                        deviceName: ev.deviceName.isEmpty ? existing.deviceName : ev.deviceName
                    )
                } else {
                    mergedEvents[ev.id] = ev
                }
            }
            for delID in payload.deletedEventIDs {
                mergedDeletions.insert(delID)
            }
            for rep in payload.reports {
                let repTS = rep.updatedAtEpoch.map(Date.init(timeIntervalSince1970:)) ?? rep.updatedAt ?? payload.createdAt
                if let existing = mergedReports[rep.id], existing.updatedAt >= repTS {
                    continue
                }
                mergedReports[rep.id] = (rep, repTS)
            }
            if let incomingAudit = payload.auditConfig {
                mergedAuditConfig = mergedAuditConfig?.merged(with: incomingAudit) ?? incomingAudit
            }
        }

        guard decodedURLs.count >= config.compactThreshold else { return 0 }

        // Keep activities before child edits/OCRs so foreign-key session references resolve cleanly
        let orderedEvents = mergedEvents.values
            .filter { !mergedDeletions.contains($0.id) }
            .sorted { lhs, rhs in
                if lhs.kind == .activity && rhs.kind != .activity { return true }
                if lhs.kind != .activity && rhs.kind == .activity { return false }
                return lhs.start < rhs.start
            }
        let orderedReports = mergedReports.values
            .map(\.record)
            .sorted { $0.start < $1.start }

        let seq = (Int(try store.syncState(forKey: "local_seq") ?? "0") ?? 0) + 1
        let chunkID = String(UUID().uuidString.prefix(8)).lowercased()
        let chunkName = String(format: "%06d-compact-%@%@", seq, chunkID, chunkSuffix)

        let payload = SyncChunkPayload(
            version: 1,
            deviceID: store.localDeviceID,
            deviceName: store.localDeviceName,
            seq: seq,
            createdAt: now,
            events: orderedEvents,
            deletedEventIDs: mergedDeletions.sorted(),
            reports: orderedReports,
            auditConfig: mergedAuditConfig
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let rawJSON = try encoder.encode(payload)
        let compressed = try SyncCrypto.compress(rawJSON)
        let aad = chunkAAD(deviceID: store.localDeviceID, chunkName: chunkName)
        let encrypted = try SyncCrypto.encrypt(compressed, key: config.key, aad: aad)

        let outURL = chunksDir.appendingPathComponent(chunkName)
        try encrypted.write(to: outURL, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: outURL.path)
        try store.setSyncState(String(seq), forKey: "local_seq")

        // Delete superseded small chunks only after the compacted chunk is durably written
        var removed = 0
        for oldURL in decodedURLs {
            if (try? fm.removeItem(at: oldURL)) != nil {
                removed += 1
            }
        }
        return removed
    }

    // MARK: - Import

    private static func importRemoteChunks(
        store: JournalStore,
        config: SyncConfig,
        devicesRoot: URL,
        localKeyFingerprint: String,
        now: Date
    ) throws -> (events: Int, deletions: Int, reports: Int, importedAuditConfig: Bool, mismatchedChunks: Int, downloadingICloudChunks: Int, peers: [SyncPeerInfo]) {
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
        var importedAuditConfig = false
        var mismatchedChunks = 0
        var downloadingICloudChunks = 0

        for deviceDir in deviceDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: deviceDir.path, isDirectory: &isDir), isDir.boolValue else { continue }
            let remoteDeviceID = deviceDir.lastPathComponent

            let manifestURL = deviceDir.appendingPathComponent("device.json")
            triggerICloudDownloadIfNeeded(for: manifestURL, in: deviceDir)
            if let manifestData = try? Data(contentsOf: manifestURL),
               let manifest = try? decoder.decode(DeviceManifest.self, from: manifestData) {
                peers.append(SyncPeerInfo(
                    deviceID: manifest.deviceID,
                    deviceName: manifest.deviceName,
                    keyFingerprint: manifest.keyFingerprint,
                    updatedAt: manifest.updatedAt,
                    isCurrentDevice: manifest.deviceID == store.localDeviceID,
                    keyMatches: manifest.keyFingerprint == localKeyFingerprint,
                    autoReportsEnabled: manifest.autoReportsEnabled ?? false,
                    reportProviderLabel: manifest.reportProviderLabel
                ))
            }

            if remoteDeviceID == store.localDeviceID { continue }

            let chunksDir = deviceDir.appendingPathComponent("chunks", isDirectory: true)
            // Do not skip hidden files so evicted iCloud `.chunk.dschunk.enc.icloud` placeholders are detected.
            guard let chunkEntries = try? fm.contentsOfDirectory(
                at: chunksDir,
                includingPropertiesForKeys: [.ubiquitousItemDownloadingStatusKey],
                options: []
            ) else { continue }

            let imported = try store.importedChunkNames(forDeviceID: remoteDeviceID)
            var pending: [URL] = []

            for entry in chunkEntries {
                let name = entry.lastPathComponent
                if let logicalName = iCloudPlaceholderLogicalName(name) {
                    if logicalName.hasSuffix(chunkSuffix) && !imported.contains(logicalName) {
                        try? fm.startDownloadingUbiquitousItem(at: entry)
                        downloadingICloudChunks += 1
                    }
                    continue
                }
                guard !name.hasPrefix("."), name.hasSuffix(chunkSuffix), !imported.contains(name) else { continue }
                if let status = try? entry.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus,
                   status == .notDownloaded {
                    try? fm.startDownloadingUbiquitousItem(at: entry)
                    downloadingICloudChunks += 1
                    continue
                }
                pending.append(entry)
            }
            pending.sort { $0.lastPathComponent < $1.lastPathComponent }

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
                let reports: [JournalStore.RemoteSyncReport] = payload.reports.map { record in
                    JournalStore.RemoteSyncReport(
                        report: StoredReport(
                            period: ReportPeriod(kind: record.kind, start: record.start, end: record.end, isManual: record.isManual),
                            state: .ready,
                            content: record.content,
                            nextAttempt: .distantPast
                        ),
                        updatedAt: record.updatedAtEpoch.map(Date.init(timeIntervalSince1970:)) ?? record.updatedAt ?? payload.createdAt,
                        originDeviceID: record.originDeviceID ?? remoteDeviceID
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

                if let remoteAudit = payload.auditConfig {
                    let localAudit = try store.loadTimeAuditConfig()
                    let merged = localAudit.merged(with: remoteAudit)
                    if merged != localAudit {
                        try store.saveTimeAuditConfig(merged)
                        try store.setSyncState(merged.contentHash(), forKey: "exported_audit_config_hash")
                        importedAuditConfig = true
                    }
                }
            }
        }

        peers.sort { lhs, rhs in
            if lhs.isCurrentDevice != rhs.isCurrentDevice { return lhs.isCurrentDevice }
            return lhs.updatedAt > rhs.updatedAt
        }

        return (totalEvents, totalDeletions, totalReports, importedAuditConfig, mismatchedChunks, downloadingICloudChunks, peers)
    }

    // MARK: - Helpers

    /// Returns the original filename if `name` is an evicted iCloud placeholder (`.foo.icloud` -> `foo`).
    static func iCloudPlaceholderLogicalName(_ name: String) -> String? {
        guard name.hasPrefix("."), name.hasSuffix(".icloud"), name.count > 8 else { return nil }
        return String(name.dropFirst().dropLast(".icloud".count))
    }

    private static func triggerICloudDownloadIfNeeded(for fileURL: URL, in parentDir: URL) {
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            if let status = try? fileURL.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus,
               status == .notDownloaded {
                try? fm.startDownloadingUbiquitousItem(at: fileURL)
            }
            return
        }
        let placeholder = parentDir.appendingPathComponent(".\(fileURL.lastPathComponent).icloud")
        if fm.fileExists(atPath: placeholder.path) {
            try? fm.startDownloadingUbiquitousItem(at: placeholder)
        }
    }

    private static func contentHash(_ text: String) -> String {
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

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

    private static func decodeReportHashCursor(_ raw: String?) -> [String: String] {
        guard let raw, let data = raw.data(using: .utf8),
              let map = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return map
    }

    private static func encodeReportHashCursor(_ map: [String: String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(map) else { return "{}" }
        return String(decoding: data, as: UTF8.self)
    }
}
