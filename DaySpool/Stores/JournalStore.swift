import Foundation
import SQLite3

final class JournalStore: @unchecked Sendable {
    private let db: OpaquePointer
    private let lock = NSRecursiveLock()
    let path: String
    let localDeviceID: String
    let localDeviceName: String
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    struct DatabaseError: LocalizedError {
        let code: Int32?
        let detail: String?

        init(code: Int32? = nil, detail: String? = nil) {
            self.code = code
            self.detail = detail
        }

        var errorDescription: String? {
            if let detail, !detail.isEmpty {
                if let code {
                    return "DaySpool could not open or update its local journal (SQLite \(code): \(detail))."
                }
                return "DaySpool could not open or update its local journal (\(detail))."
            }
            return "DaySpool could not open or update its local journal."
        }
    }

    static var dataDirectoryURL: URL? {
        try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                     appropriateFor: nil, create: false)
            .appendingPathComponent("DaySpool", isDirectory: true)
    }

    static func local(deviceID: String? = nil, deviceName: String? = nil) throws -> JournalStore {
        let folder = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                 appropriateFor: nil, create: true)
            .appendingPathComponent("DaySpool", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        return try JournalStore(
            path: folder.appendingPathComponent("journal.sqlite").path,
            deviceID: deviceID,
            deviceName: deviceName
        )
    }

    init(path: String, deviceID: String? = nil, deviceName: String? = nil) throws {
        self.path = path
        self.localDeviceID = deviceID ?? SyncDeviceIdentity.currentDeviceID()
        self.localDeviceName = deviceName ?? SyncDeviceIdentity.currentDeviceName()
        var handle: OpaquePointer?
        let result = sqlite3_open_v2(path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil)
        guard result == SQLITE_OK, let handle else {
            let message = handle.flatMap { sqlite3_errmsg($0) }.map { String(cString: $0) }
            sqlite3_close(handle)
            throw DatabaseError(code: result, detail: message)
        }
        db = handle
        do {
            if path != ":memory:" {
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
            }
            try script("""
                PRAGMA busy_timeout = 15000;
                PRAGMA foreign_keys = ON;
                PRAGMA secure_delete = ON;
                PRAGMA temp_store = MEMORY;
                """)
            if path != ":memory:" {
                try? script("PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL;")
            }
            try script("""
                CREATE TABLE IF NOT EXISTS events (
                    id TEXT PRIMARY KEY, kind TEXT NOT NULL, start REAL NOT NULL, end REAL NOT NULL,
                    bundle TEXT NOT NULL, app TEXT NOT NULL, window TEXT NOT NULL, body TEXT NOT NULL,
                    session TEXT REFERENCES events(id) ON DELETE CASCADE,
                    meta TEXT,
                    device_id TEXT,
                    device_name TEXT,
                    updated_at REAL
                );
                CREATE INDEX IF NOT EXISTS events_start ON events(start);
                CREATE INDEX IF NOT EXISTS events_session ON events(session);
                CREATE INDEX IF NOT EXISTS events_kind_start ON events(kind, start DESC);
                CREATE INDEX IF NOT EXISTS events_bundle_start ON events(bundle, start DESC);
                CREATE TABLE IF NOT EXISTS reports (
                    id TEXT PRIMARY KEY, kind TEXT NOT NULL, start REAL NOT NULL, end REAL NOT NULL,
                    state TEXT NOT NULL DEFAULT 'pending', next_attempt REAL NOT NULL DEFAULT 0, content TEXT,
                    updated_at REAL,
                    origin_device_id TEXT
                );
                CREATE INDEX IF NOT EXISTS reports_range ON reports(kind, start, end);
                CREATE TABLE IF NOT EXISTS metadata (key TEXT PRIMARY KEY, value REAL NOT NULL);
                CREATE TABLE IF NOT EXISTS tombstones (
                    event_id TEXT PRIMARY KEY,
                    deleted_at REAL NOT NULL,
                    device_id TEXT NOT NULL
                );
                CREATE INDEX IF NOT EXISTS tombstones_deleted_at ON tombstones(deleted_at);
                CREATE TABLE IF NOT EXISTS sync_state (
                    key TEXT PRIMARY KEY,
                    value TEXT NOT NULL
                );
                CREATE TABLE IF NOT EXISTS sync_imported_chunks (
                    device_id TEXT NOT NULL,
                    chunk_name TEXT NOT NULL,
                    imported_at REAL NOT NULL,
                    PRIMARY KEY(device_id, chunk_name)
                );
                CREATE TABLE IF NOT EXISTS assistant_messages (
                    id TEXT PRIMARY KEY,
                    role TEXT NOT NULL,
                    text TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    meta TEXT
                );
                CREATE INDEX IF NOT EXISTS assistant_messages_created ON assistant_messages(created_at);
                """)
            let columns = Set(try query("PRAGMA table_info(events)", row: { Self.text($0, 1) }))
            if !columns.contains("meta") {
                try script("ALTER TABLE events ADD COLUMN meta TEXT;")
            }
            if !columns.contains("device_id") {
                try script("ALTER TABLE events ADD COLUMN device_id TEXT;")
            }
            if !columns.contains("device_name") {
                try script("ALTER TABLE events ADD COLUMN device_name TEXT;")
            }
            if !columns.contains("updated_at") {
                try script("ALTER TABLE events ADD COLUMN updated_at REAL;")
                try script("UPDATE events SET updated_at = MAX(start, end) WHERE updated_at IS NULL;")
            }
            try script("CREATE INDEX IF NOT EXISTS events_updated_at ON events(updated_at);")
            let reportColumns = Set(try query("PRAGMA table_info(reports)", row: { Self.text($0, 1) }))
            if !reportColumns.contains("updated_at") {
                try script("ALTER TABLE reports ADD COLUMN updated_at REAL;")
            }
            if !reportColumns.contains("origin_device_id") {
                try script("ALTER TABLE reports ADD COLUMN origin_device_id TEXT;")
            }
        } catch {
            sqlite3_close(handle)
            throw error
        }
    }

    deinit { sqlite3_close(db) }

    func insert(_ event: JournalEvent) throws {
        let now = Date()
        let updatedAt = max(now, max(event.start, event.end))
        try execute("""
            INSERT INTO events(id, kind, start, end, bundle, app, window, body, session, meta, device_id, device_name, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, [
            event.id, event.kind.rawValue, event.start, event.end, event.bundleID, event.appName,
            event.window, event.body, event.sessionID, event.meta,
            event.deviceID ?? localDeviceID, event.deviceName ?? localDeviceName, updatedAt
        ])
    }

    func insertBatch(_ events: [JournalEvent]) throws {
        guard !events.isEmpty else { return }
        try transaction {
            for event in events { try insert(event) }
        }
    }

    func extend(_ id: String, to end: Date) throws {
        let now = max(Date(), end)
        try execute("UPDATE events SET end = MAX(end, ?), updated_at = MAX(COALESCE(updated_at, 0), ?) WHERE id = ? AND kind = 'activity'",
                    [end, now, id])
    }

    func updateEventBody(_ id: String, body: String, end: Date) throws {
        let now = max(Date(), end)
        try execute("UPDATE events SET body = ?, end = MAX(end, ?), updated_at = MAX(COALESCE(updated_at, 0), ?) WHERE id = ?",
                    [body, end, now, id])
    }

    func updateActivityWindow(_ id: String, window: String) throws {
        let trimmed = window.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let now = Date()
        try execute("UPDATE events SET window = ?, updated_at = MAX(COALESCE(updated_at, 0), ?) WHERE id = ? AND kind = 'activity'",
                    [trimmed, now, id])
    }

    func recent(search: String = "", kind: EventKind? = nil, limit: Int = 350) throws -> [JournalEvent] {
        if let kind {
            if search.isEmpty {
                return try query("SELECT * FROM events WHERE kind = ? ORDER BY start DESC LIMIT ?",
                                 [kind.rawValue, limit], row: Self.event)
            }
            return try query("""
                SELECT * FROM events WHERE kind = ?
                AND instr(lower(app || ' ' || window || ' ' || body), lower(?)) > 0
                ORDER BY start DESC LIMIT ?
                """, [kind.rawValue, search, limit], row: Self.event)
        }
        if search.isEmpty {
            return try query("SELECT * FROM events ORDER BY start DESC LIMIT ?", [limit], row: Self.event)
        }
        return try query("""
            SELECT * FROM events
            WHERE instr(lower(app || ' ' || window || ' ' || body), lower(?)) > 0
            ORDER BY start DESC LIMIT ?
            """, [search, limit], row: Self.event)
    }

    func queryEvents(in interval: DateInterval? = nil, search: String = "", kinds: Set<EventKind>? = nil,
                     bundleID: String? = nil, limit: Int = 200, offset: Int = 0) throws -> [JournalEvent] {
        var clauses: [String] = []
        var params: [Any?] = []

        if let interval {
            clauses.append("start < ? AND (start >= ? OR end > ?)")
            params.append(interval.end)
            params.append(interval.start)
            params.append(interval.start)
        }
        if let kinds {
            if kinds.isEmpty { return [] }
            let sorted = kinds.map(\.rawValue).sorted()
            if sorted.count == 1 {
                clauses.append("kind = ?")
                params.append(sorted[0])
            } else if sorted.count < EventKind.allCases.count {
                let placeholders = Array(repeating: "?", count: sorted.count).joined(separator: ", ")
                clauses.append("kind IN (\(placeholders))")
                params.append(contentsOf: sorted)
            }
        }
        if let bundleID, !bundleID.isEmpty {
            clauses.append("bundle = ?")
            params.append(bundleID)
        }
        let trimmed = search.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            clauses.append("instr(lower(app || ' ' || window || ' ' || body), lower(?)) > 0")
            params.append(trimmed)
        }

        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        params.append(limit)
        params.append(offset)
        return try query("SELECT * FROM events \(whereSQL) ORDER BY start DESC LIMIT ? OFFSET ?", params, row: Self.event)
    }

    func childEvents(forSessionID sessionID: String) throws -> [JournalEvent] {
        try query("SELECT * FROM events WHERE session = ? ORDER BY start ASC", [sessionID], row: Self.event)
    }

    /// Lightweight, unbounded projection of all activity sessions overlapping `interval`.
    /// For bare/untitled sessions (duration >= 10s), also attaches a compact snippet from child OCR/edit
    /// events so historical bare-title sessions can still be accurately classified instead of dropped.
    func activitySamples(in interval: DateInterval) throws -> [ActivitySample] {
        struct RawRow {
            let id: String
            let start: Date
            let end: Date
            let bundleID: String
            let appName: String
            let window: String
        }
        let rows = try query("""
            SELECT id, start, end, bundle, app, window FROM events
            WHERE kind = 'activity' AND start < ? AND (start >= ? OR end > ?)
            ORDER BY start ASC
            """, [interval.end, interval.start, interval.start]) { row -> RawRow? in
            guard let id = Self.text(row, 0) else { return nil }
            return RawRow(
                id: id,
                start: Self.date(row, 1),
                end: Self.date(row, 2),
                bundleID: Self.text(row, 3) ?? "",
                appName: Self.text(row, 4) ?? "Unknown",
                window: Self.text(row, 5) ?? ""
            )
        }

        // Batch-fetch first child edit/OCR snippet only for bare-title sessions lasting >= 10s.
        let bareIDs = rows.compactMap { row -> String? in
            guard row.end.timeIntervalSince(row.start) >= 10,
                  AccessibilityReader.isBareTitle(row.window, appName: row.appName) else { return nil }
            return row.id
        }
        var contextBySession: [String: String] = [:]
        if !bareIDs.isEmpty {
            let chunkSize = 400
            for startIdx in stride(from: 0, to: bareIDs.count, by: chunkSize) {
                let slice = Array(bareIDs[startIdx..<min(startIdx + chunkSize, bareIDs.count)])
                let placeholders = Array(repeating: "?", count: slice.count).joined(separator: ", ")
                let childRows = try query("""
                    SELECT session, kind, body FROM events
                    WHERE session IN (\(placeholders)) AND kind IN ('edit', 'ocr') AND body != ''
                    ORDER BY CASE kind WHEN 'edit' THEN 0 ELSE 1 END, start ASC
                    """, slice) { row -> (String, String)? in
                    guard let sid = Self.text(row, 0), let body = Self.text(row, 2) else { return nil }
                    return (sid, String(body.prefix(240)))
                }
                for (sid, body) in childRows where contextBySession[sid] == nil {
                    contextBySession[sid] = body
                }
            }
        }

        return rows.map { row in
            ActivitySample(
                start: row.start,
                end: row.end,
                bundleID: row.bundleID,
                appName: row.appName,
                window: row.window,
                contextHint: contextBySession[row.id]
            )
        }
    }

    // MARK: - Time Audit Config & Assistant Messages

    private static let timeAuditConfigKey = "time_audit_config_json"

    func loadTimeAuditConfig() throws -> TimeAuditConfig {
        guard let raw = try syncState(forKey: Self.timeAuditConfigKey),
              let data = raw.data(using: .utf8) else {
            return .defaultConfig()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(TimeAuditConfig.self, from: data)) ?? .defaultConfig()
    }

    func saveTimeAuditConfig(_ config: TimeAuditConfig) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let json = String(decoding: try encoder.encode(config), as: UTF8.self)
        try setSyncState(json, forKey: Self.timeAuditConfigKey)
    }

    func loadAssistantMessages(limit: Int = 80) throws -> [AssistantChatMessage] {
        let rows = try query("""
            SELECT id, role, text, created_at, meta FROM assistant_messages
            ORDER BY created_at DESC LIMIT ?
            """, [limit]) { row -> AssistantChatMessage? in
            guard let id = Self.text(row, 0),
                  let roleStr = Self.text(row, 1),
                  let role = AssistantChatMessage.Role(rawValue: roleStr),
                  let text = Self.text(row, 2) else { return nil }
            let createdAt = Self.date(row, 3)
            var summaries: [String] = []
            var followUps: [AssistantFollowUp] = []
            if let metaStr = Self.text(row, 4), let data = metaStr.data(using: .utf8) {
                struct Meta: Codable {
                    let appliedSummaries: [String]?
                    let followUps: [AssistantFollowUp]?
                }
                if let parsed = try? JSONDecoder().decode(Meta.self, from: data) {
                    summaries = parsed.appliedSummaries ?? []
                    followUps = parsed.followUps ?? []
                }
            }
            return AssistantChatMessage(
                id: id,
                role: role,
                text: text,
                createdAt: createdAt,
                appliedSummaries: summaries,
                followUps: followUps
            )
        }
        return rows.reversed()
    }

    func appendAssistantMessage(_ message: AssistantChatMessage) throws {
        struct Meta: Codable {
            let appliedSummaries: [String]
            let followUps: [AssistantFollowUp]
        }
        let metaJSON: String?
        if message.appliedSummaries.isEmpty && message.followUps.isEmpty {
            metaJSON = nil
        } else {
            let data = try JSONEncoder().encode(Meta(appliedSummaries: message.appliedSummaries, followUps: message.followUps))
            metaJSON = String(decoding: data, as: UTF8.self)
        }
        try execute("""
            INSERT OR REPLACE INTO assistant_messages(id, role, text, created_at, meta)
            VALUES (?, ?, ?, ?, ?)
            """, [message.id, message.role.rawValue, message.text, message.createdAt, metaJSON])
    }

    func clearAssistantMessages() throws {
        try execute("DELETE FROM assistant_messages")
    }

    func daySummary(for day: Date, calendar: Calendar) throws -> DaySummary {
        guard let dayInterval = calendar.dateInterval(of: .day, for: day) else {
            return .empty(for: day)
        }
        let dayStart = dayInterval.start
        let dayEnd = dayInterval.end

        // Event counts by kind for the day
        var counts: [EventKind: Int] = [:]
        let countRows = try query("""
            SELECT kind, COUNT(*) FROM events
            WHERE start < ? AND (start >= ? OR end > ?)
            GROUP BY kind
            """, [dayEnd, dayStart, dayStart]) { row -> (EventKind, Int)? in
            guard let kind = Self.text(row, 0).flatMap(EventKind.init) else { return nil }
            return (kind, Int(sqlite3_column_int64(row, 1)))
        }
        for (kind, count) in countRows { counts[kind] = count }

        // Activity sessions overlapping the day for accurate duration & hourly distribution
        struct RawSession {
            let start: Date
            let end: Date
            let bundleID: String
            let appName: String
        }
        let sessions = try query("""
            SELECT start, end, bundle, app FROM events
            WHERE kind = 'activity' AND start < ? AND (start >= ? OR end > ?)
            ORDER BY start ASC
            """, [dayEnd, dayStart, dayStart]) { row -> RawSession in
            RawSession(
                start: Self.date(row, 0),
                end: Self.date(row, 1),
                bundleID: Self.text(row, 2) ?? "",
                appName: Self.text(row, 3) ?? "Unknown"
            )
        }

        var totalSeconds: TimeInterval = 0
        var appDurations: [String: (name: String, duration: TimeInterval, count: Int)] = [:]
        var hourlyTotals = Array(repeating: TimeInterval(0), count: 24)
        var hourlyAppDurations: [[String: (name: String, duration: TimeInterval)]] = Array(repeating: [:], count: 24)

        for session in sessions {
            let clampedStart = max(session.start, dayStart)
            let clampedEnd = min(max(session.end, session.start), dayEnd)
            let duration = max(0, clampedEnd.timeIntervalSince(clampedStart))
            totalSeconds += duration

            let key = session.bundleID.isEmpty ? session.appName : session.bundleID
            var existing = appDurations[key] ?? (name: session.appName, duration: 0, count: 0)
            existing.duration += duration
            existing.count += 1
            if !session.appName.isEmpty { existing.name = session.appName }
            appDurations[key] = existing

            guard duration > 0 else { continue }
            var cursor = clampedStart
            while cursor < clampedEnd {
                let hour = calendar.component(.hour, from: cursor)
                guard (0..<24).contains(hour) else { break }
                let nextHour = calendar.date(byAdding: .hour, value: 1, to: calendar.dateInterval(of: .hour, for: cursor)?.start ?? cursor) ?? clampedEnd
                let sliceEnd = min(clampedEnd, nextHour)
                let slice = max(0, sliceEnd.timeIntervalSince(cursor))
                hourlyTotals[hour] += slice
                var appBucket = hourlyAppDurations[hour][key] ?? (name: session.appName, duration: 0)
                appBucket.duration += slice
                hourlyAppDurations[hour][key] = appBucket
                if sliceEnd <= cursor { break }
                cursor = sliceEnd
            }
        }

        let appUsage = appDurations.map { key, value in
            AppUsageSummary(bundleID: key, appName: value.name, duration: value.duration, sessionCount: value.count)
        }.sorted {
            if $0.duration != $1.duration { return $0.duration > $1.duration }
            return $0.sessionCount > $1.sessionCount
        }

        let hourlyBuckets = (0..<24).map { hour -> HourlyActivityBucket in
            let top = hourlyAppDurations[hour].max { $0.value.duration < $1.value.duration }
            return HourlyActivityBucket(
                hour: hour,
                activeSeconds: min(3600, hourlyTotals[hour]),
                topAppName: top?.value.name,
                topBundleID: top?.key
            )
        }

        return DaySummary(
            dayStart: dayStart,
            totalActiveSeconds: totalSeconds,
            appUsage: appUsage,
            hourlyActivity: hourlyBuckets,
            counts: counts
        )
    }

    func activeDays(calendar: Calendar, limit: Int = 90) throws -> [Date] {
        // Compute distinct local dates quickly via SQLite's localtime date grouping or bounded scan.
        let timestamps = try query("""
            SELECT DISTINCT CAST(start / 3600 AS INTEGER) * 3600 AS bucket
            FROM events
            ORDER BY bucket DESC
            LIMIT 4000
            """) { row -> Date in
            Self.date(row, 0)
        }
        var seen = Set<Date>()
        var days: [Date] = []
        for date in timestamps {
            let startOfDay = calendar.startOfDay(for: date)
            if seen.insert(startOfDay).inserted {
                days.append(startOfDay)
                if days.count >= limit { break }
            }
        }
        return days.sorted(by: >)
    }

    func databaseStats() throws -> DatabaseStats {
        var counts: [EventKind: Int] = [:]
        let rows = try query("SELECT kind, COUNT(*) FROM events GROUP BY kind") { row -> (EventKind, Int)? in
            guard let kind = Self.text(row, 0).flatMap(EventKind.init) else { return nil }
            return (kind, Int(sqlite3_column_int64(row, 1)))
        }
        for (kind, count) in rows { counts[kind] = count }

        let reportRows = try query("SELECT state, COUNT(*) FROM reports GROUP BY state") { row -> (String, Int)? in
            guard let state = Self.text(row, 0) else { return nil }
            return (state, Int(sqlite3_column_int64(row, 1)))
        }
        let totalReports = reportRows.reduce(0) { $0 + $1.1 }
        let readyReports = reportRows.first { $0.0 == ReportState.ready.rawValue }?.1 ?? 0

        var fileSize: Int64 = 0
        if path != ":memory:" {
            let paths = [path, path + "-wal", path + "-shm"]
            for candidate in paths {
                if let attrs = try? FileManager.default.attributesOfItem(atPath: candidate),
                   let size = attrs[.size] as? NSNumber {
                    fileSize += size.int64Value
                }
            }
        }
        return DatabaseStats(
            counts: counts,
            totalReports: totalReports,
            readyReports: readyReports,
            fileSizeBytes: fileSize,
            filePath: path == ":memory:" ? nil : path
        )
    }

    func resetReport(_ period: ReportPeriod) throws {
        try execute("UPDATE reports SET state = 'pending', content = NULL, next_attempt = 0 WHERE id = ?", [period.id])
    }

    func deleteReport(_ period: ReportPeriod) throws {
        try execute("DELETE FROM reports WHERE id = ?", [period.id])
    }

    func event(id: String) throws -> JournalEvent? {
        try query("SELECT * FROM events WHERE id = ?", [id], row: Self.event).first
    }

    func evidence(for period: ReportPeriod, filesSince: Date? = nil) throws -> [JournalEvent] {
        // Keep all user-typed text edits and generous OCR/activity/file slices,
        // prioritizing edits -> OCR -> activity -> files so completion signals are never dropped.
        try query("""
            WITH candidates AS (
                SELECT *, ROW_NUMBER() OVER (
                    PARTITION BY kind, CAST((MAX(start, ?) - ?) / 600 AS INTEGER)
                    ORDER BY start DESC
                ) AS position,
                CASE kind
                    WHEN 'edit' THEN 0
                    WHEN 'ocr' THEN 1
                    WHEN 'activity' THEN 2
                    ELSE 3
                END AS priority
                FROM events WHERE start < ? AND (start >= ? OR end > ?) AND (kind != 'file' OR start >= ?)
            )
            SELECT id, kind, start, end, bundle, app, window, body, session, meta, device_id, device_name
            FROM candidates
            WHERE kind = 'edit'
               OR (kind = 'ocr' AND position <= 6)
               OR (kind = 'activity' AND position <= 4)
               OR (kind = 'file' AND position <= 2)
            ORDER BY priority, position, start DESC
            """, [period.start, period.start, period.end, period.start, period.start, filesSince], row: Self.event)
    }

    @discardableResult
    func enqueueClosed(now: Date, calendar: Calendar) throws -> Bool {
        guard let first = try query("SELECT MIN(start) FROM events", row: { row in
            sqlite3_column_type(row, 0) == SQLITE_NULL ? nil : Self.date(row, 0)
        }).first else { return false }
        let scan = try query("SELECT value FROM metadata WHERE key = 'last_scan'", row: { Self.date($0, 0) }).first
        let begin = min(now, max(first, scan ?? first))
        var insertedAny = false
        try transaction {
            for kind in ReportKind.activeCases {
                for period in ReportCalendar.closedPeriods(kind: kind, first: begin, now: now, calendar: calendar) {
                    let hasEvents = try query("""
                        SELECT 1 FROM events WHERE start < ? AND (start >= ? OR end > ?) LIMIT 1
                        """, [period.end, period.start, period.start], row: { _ in true }).first ?? false
                    if hasEvents {
                        if try enqueueIfAbsent(period) {
                            insertedAny = true
                        }
                    }
                }
            }
            try execute("INSERT OR REPLACE INTO metadata VALUES ('last_scan', ?)", [now])
        }
        return insertedAny
    }

    func enqueue(_ period: ReportPeriod) throws {
        _ = try enqueueIfAbsent(period)
    }

    private func enqueueIfAbsent(_ period: ReportPeriod) throws -> Bool {
        lock.lock()
        defer { lock.unlock() }
        try execute("INSERT OR IGNORE INTO reports(id, kind, start, end) VALUES (?, ?, ?, ?)",
                    [period.id, period.kind.rawValue, period.start, period.end])
        return sqlite3_changes(db) > 0
    }

    func due(now: Date, after cutoff: Date = .distantPast) throws -> StoredReport? {
        try query("""
            SELECT r.* FROM reports r WHERE r.state != 'ready' AND r.next_attempt <= ?
            AND r.kind IN ('day', 'week')
            AND r.id NOT LIKE 'manual:%' AND r.end > ?
            AND NOT EXISTS (
                SELECT 1 FROM reports c
                WHERE c.kind = CASE r.kind WHEN 'week' THEN 'day' ELSE '' END
                AND c.start >= r.start AND c.end <= r.end AND c.state != 'ready'
                AND c.id NOT LIKE 'manual:%' AND c.end > ?
            )
            ORDER BY CASE r.kind WHEN 'day' THEN 0 ELSE 1 END, r.start DESC LIMIT 1
            """, [now, cutoff, cutoff], row: Self.report).first
    }

    func reports(kind: ReportKind? = nil, inside parent: ReportPeriod? = nil, after cutoff: Date = .distantPast) throws -> [StoredReport] {
        if let kind, let parent {
            return try query("""
                SELECT * FROM reports WHERE kind = ? AND start >= ? AND end <= ?
                AND id NOT LIKE 'manual:%' AND end > ? ORDER BY start
                """, [kind.rawValue, parent.start, parent.end, cutoff], row: Self.report)
        }
        if let kind {
            return try query("SELECT * FROM reports WHERE kind = ? ORDER BY start DESC LIMIT 250",
                             [kind.rawValue], row: Self.report)
        }
        return try ReportKind.allCases.flatMap { try reports(kind: $0) }
    }

    func save(_ report: ReportContent, for period: ReportPeriod) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let content = String(decoding: try encoder.encode(report), as: UTF8.self)
        let now = Date()
        try execute("UPDATE reports SET state = 'ready', content = ?, next_attempt = 0, updated_at = ?, origin_device_id = ? WHERE id = ?",
                    [content, now, localDeviceID, period.id])
    }

    func fail(_ period: ReportPeriod, retry: Date) throws {
        try execute("UPDATE reports SET state = 'failed', next_attempt = ? WHERE id = ?", [retry, period.id])
    }

    func retryFailed() throws {
        try execute("UPDATE reports SET state = 'pending', next_attempt = 0 WHERE state = 'failed' AND id NOT LIKE 'manual:%'")
    }

    func remove(_ event: JournalEvent) throws {
        try transaction {
            let deletedAt = Date()
            let affectedIDs = try query("SELECT id FROM events WHERE id = ? OR session = ?", [event.id, event.id]) { row in
                Self.text(row, 0)
            }
            let last = try query("SELECT MAX(end) FROM events WHERE id = ? OR session = ?",
                                 [event.id, event.id]) { row -> Date? in
                sqlite3_column_type(row, 0) == SQLITE_NULL ? nil : Self.date(row, 0)
            }.first ?? event.end
            for victimID in affectedIDs {
                try execute("INSERT OR REPLACE INTO tombstones(event_id, deleted_at, device_id) VALUES (?, ?, ?)",
                            [victimID, deletedAt, localDeviceID])
            }
            try execute("DELETE FROM events WHERE id = ?", [event.id])
            try execute("""
                UPDATE reports SET state = 'pending', content = NULL, next_attempt = 0
                WHERE start <= ? AND end > ?
                """, [last, event.start])
            try execute("""
                DELETE FROM reports WHERE NOT EXISTS (
                    SELECT 1 FROM events e WHERE e.start < reports.end
                    AND (e.start >= reports.start OR e.end > reports.start)
                )
                """)
        }
    }

    func removeAll() throws {
        try transaction {
            try script("DELETE FROM events; DELETE FROM reports; DELETE FROM metadata; DELETE FROM tombstones; DELETE FROM sync_state; DELETE FROM sync_imported_chunks;")
        }
    }

    // MARK: - Sync Support

    func syncState(forKey key: String) throws -> String? {
        try query("SELECT value FROM sync_state WHERE key = ?", [key], row: { Self.text($0, 0) }).first
    }

    func setSyncState(_ value: String, forKey key: String) throws {
        try execute("INSERT OR REPLACE INTO sync_state(key, value) VALUES (?, ?)", [key, value])
    }

    func importedChunkNames(forDeviceID deviceID: String) throws -> Set<String> {
        let rows = try query("SELECT chunk_name FROM sync_imported_chunks WHERE device_id = ?", [deviceID]) {
            Self.text($0, 0)
        }
        return Set(rows)
    }

    func localEventsForSync(updatedAfter: Date, kinds: Set<EventKind>, limit: Int = 500) throws -> [(event: JournalEvent, updatedAt: Date)] {
        guard !kinds.isEmpty else { return [] }
        let sortedKinds = kinds.map(\.rawValue).sorted()
        let placeholders = Array(repeating: "?", count: sortedKinds.count).joined(separator: ", ")
        var params: [Any?] = [localDeviceID, updatedAfter]
        params.append(contentsOf: sortedKinds)
        params.append(limit)
        let rows = try query("""
            SELECT id, kind, start, end, bundle, app, window, body, session, meta, device_id, device_name,
                   COALESCE(updated_at, MAX(start, end)) AS ts
            FROM events
            WHERE (device_id IS NULL OR device_id = ?)
              AND COALESCE(updated_at, MAX(start, end)) > ?
              AND kind IN (\(placeholders))
            ORDER BY ts ASC, id ASC
            LIMIT ?
            """, params) { row -> (JournalEvent, Date)? in
            guard let ev = Self.event(row) else { return nil }
            let ts = Self.date(row, 12)
            return (ev, ts)
        }
        return rows
    }

    func localTombstonesForSync(deletedAfter: Date, limit: Int = 500) throws -> [(eventID: String, deletedAt: Date)] {
        try query("""
            SELECT event_id, deleted_at FROM tombstones
            WHERE device_id = ? AND deleted_at > ?
            ORDER BY deleted_at ASC
            LIMIT ?
            """, [localDeviceID, deletedAfter, limit]) { row -> (String, Date)? in
            guard let id = Self.text(row, 0) else { return nil }
            return (id, Self.date(row, 1))
        }
    }

    struct SyncableReport: Sendable {
        let report: StoredReport
        let contentJSON: String
        let updatedAt: Date
        let originDeviceID: String
    }

    struct RemoteSyncReport: Sendable {
        let report: StoredReport
        let updatedAt: Date
        let originDeviceID: String
    }

    func localReadyReportsForSync() throws -> [SyncableReport] {
        try query("""
            SELECT id, kind, start, end, state, next_attempt, content, updated_at, origin_device_id
            FROM reports
            WHERE state = 'ready' AND content IS NOT NULL
              AND (origin_device_id IS NULL OR origin_device_id = ?)
            ORDER BY start ASC
            """, [localDeviceID]) { row -> SyncableReport? in
            guard let stored = Self.report(row), let rawJSON = Self.text(row, 6) else { return nil }
            let colCount = sqlite3_column_count(row)
            let updatedAt: Date
            if colCount > 7 && sqlite3_column_type(row, 7) != SQLITE_NULL {
                updatedAt = Self.date(row, 7)
            } else {
                updatedAt = stored.period.end
            }
            let origin = (colCount > 8 ? Self.text(row, 8) : nil) ?? localDeviceID
            return SyncableReport(report: stored, contentJSON: rawJSON, updatedAt: updatedAt, originDeviceID: origin)
        }
    }

    func applyRemoteChunk(
        deviceID: String,
        chunkName: String,
        events: [JournalEvent],
        deletedEventIDs: [String],
        reports: [RemoteSyncReport],
        importedAt: Date = Date()
    ) throws -> (eventsApplied: Int, deletionsApplied: Int, reportsApplied: Int) {
        var eventsApplied = 0
        var deletionsApplied = 0
        var reportsApplied = 0

        try transaction {
            let already = try query(
                "SELECT 1 FROM sync_imported_chunks WHERE device_id = ? AND chunk_name = ? LIMIT 1",
                [deviceID, chunkName],
                row: { _ in true }
            ).first ?? false
            if already { return }

            let tombstoneSet = Set(try query("SELECT event_id FROM tombstones", row: { Self.text($0, 0) }))
            let orderedEvents = events.sorted { lhs, rhs in
                if lhs.kind == .activity && rhs.kind != .activity { return true }
                if lhs.kind != .activity && rhs.kind == .activity { return false }
                return lhs.start < rhs.start
            }

            for ev in orderedEvents {
                if tombstoneSet.contains(ev.id) { continue }
                var resolvedSession: String? = ev.sessionID
                if let sid = ev.sessionID {
                    let parentExists = try query("SELECT 1 FROM events WHERE id = ? LIMIT 1", [sid], row: { _ in true }).first ?? false
                    if !parentExists { resolvedSession = nil }
                }
                let updatedAt = max(ev.start, ev.end)
                try execute("""
                    INSERT INTO events(id, kind, start, end, bundle, app, window, body, session, meta, device_id, device_name, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        end = MAX(events.end, excluded.end),
                        window = CASE WHEN excluded.window != '' THEN excluded.window ELSE events.window END,
                        body = CASE WHEN excluded.body != '' THEN excluded.body ELSE events.body END,
                        meta = COALESCE(excluded.meta, events.meta),
                        device_id = COALESCE(excluded.device_id, events.device_id),
                        device_name = COALESCE(excluded.device_name, events.device_name)
                    """, [
                    ev.id, ev.kind.rawValue, ev.start, ev.end, ev.bundleID, ev.appName,
                    ev.window, ev.body, resolvedSession, ev.meta,
                    ev.deviceID ?? deviceID, ev.deviceName ?? "", updatedAt
                ])
                eventsApplied += 1
            }

            for deletedID in deletedEventIDs {
                try execute("INSERT OR REPLACE INTO tombstones(event_id, deleted_at, device_id) VALUES (?, ?, ?)",
                            [deletedID, importedAt, deviceID])
                if let existing = try query("SELECT * FROM events WHERE id = ?", [deletedID], row: Self.event).first {
                    let last = try query("SELECT MAX(end) FROM events WHERE id = ? OR session = ?",
                                         [existing.id, existing.id]) { row -> Date? in
                        sqlite3_column_type(row, 0) == SQLITE_NULL ? nil : Self.date(row, 0)
                    }.first ?? existing.end
                    try execute("DELETE FROM events WHERE id = ?", [existing.id])
                    try execute("""
                        UPDATE reports SET state = 'pending', content = NULL, next_attempt = 0
                        WHERE start <= ? AND end > ?
                        """, [last, existing.start])
                    deletionsApplied += 1
                }
            }

            let reportEncoder = JSONEncoder()
            reportEncoder.outputFormatting = [.sortedKeys]
            for incoming in reports {
                let report = incoming.report
                guard report.state == .ready, let content = report.content else { continue }
                let json = String(decoding: try reportEncoder.encode(content), as: UTF8.self)
                let existing = try query(
                    "SELECT state, updated_at, content, origin_device_id FROM reports WHERE id = ?",
                    [report.period.id]
                ) { row -> (state: String, updatedAt: Double, content: String?, origin: String?)? in
                    guard let state = Self.text(row, 0) else { return nil }
                    let ts = sqlite3_column_type(row, 1) == SQLITE_NULL ? 0 : sqlite3_column_double(row, 1)
                    return (state, ts, Self.text(row, 2), Self.text(row, 3))
                }.first

                let remoteTS = incoming.updatedAt.timeIntervalSince1970
                if let existing, existing.state == "ready" {
                    // Only overwrite an existing ready report when the remote copy is strictly newer and differs.
                    guard existing.content != json, remoteTS > existing.updatedAt else { continue }
                }

                try execute("""
                    INSERT INTO reports(id, kind, start, end, state, next_attempt, content, updated_at, origin_device_id)
                    VALUES (?, ?, ?, ?, 'ready', 0, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET
                        state = 'ready',
                        content = excluded.content,
                        next_attempt = 0,
                        updated_at = excluded.updated_at,
                        origin_device_id = excluded.origin_device_id
                    """, [
                    report.period.id, report.period.kind.rawValue, report.period.start, report.period.end,
                    json, incoming.updatedAt, incoming.originDeviceID
                ])
                reportsApplied += 1
            }

            try execute("INSERT OR IGNORE INTO sync_imported_chunks(device_id, chunk_name, imported_at) VALUES (?, ?, ?)",
                        [deviceID, chunkName, importedAt])
        }

        return (eventsApplied, deletionsApplied, reportsApplied)
    }

    private func transaction(_ operation: () throws -> Void) throws {
        lock.lock()
        defer { lock.unlock() }
        try script("BEGIN IMMEDIATE")
        do {
            try operation()
            try script("COMMIT")
        } catch {
            try? script("ROLLBACK")
            throw error
        }
    }

    private func currentDatabaseError(fallback: String? = nil) -> DatabaseError {
        let code = sqlite3_errcode(db)
        let msg = sqlite3_errmsg(db).map { String(cString: $0) } ?? fallback
        return DatabaseError(code: code == SQLITE_OK ? nil : code, detail: msg)
    }

    private func script(_ sql: String) throws {
        lock.lock()
        defer { lock.unlock() }
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw currentDatabaseError() }
    }

    private func execute(_ sql: String, _ values: [Any?] = []) throws {
        _ = try query(sql, values) { _ in true }
    }

    private func query<T>(_ sql: String, _ values: [Any?] = [], row: (OpaquePointer) -> T?) throws -> [T] {
        lock.lock()
        defer { lock.unlock() }
        var prepared: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &prepared, nil) == SQLITE_OK, let statement = prepared else {
            throw currentDatabaseError()
        }
        defer { sqlite3_finalize(statement) }
        for (i, value) in values.enumerated() {
            let index = Int32(i + 1)
            let result: Int32
            switch value {
            case let value as String:
                result = value.withCString { sqlite3_bind_text(statement, index, $0, Int32(value.utf8.count), Self.transient) }
            case let value as Date: result = sqlite3_bind_double(statement, index, value.timeIntervalSince1970)
            case let value as Int: result = sqlite3_bind_int64(statement, index, Int64(value))
            case nil: result = sqlite3_bind_null(statement, index)
            default: throw DatabaseError(detail: "unsupported SQLite bind parameter")
            }
            guard result == SQLITE_OK else { throw currentDatabaseError() }
        }
        var rows: [T] = []
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: if let value = row(statement) { rows.append(value) }
            case SQLITE_DONE: return rows
            default: throw currentDatabaseError()
            }
        }
    }

    private static func text(_ row: OpaquePointer, _ index: Int32) -> String? {
        guard let raw = sqlite3_column_text(row, index) else { return nil }
        return String(decoding: UnsafeBufferPointer(start: raw, count: Int(sqlite3_column_bytes(row, index))), as: UTF8.self)
    }

    private static func date(_ row: OpaquePointer, _ index: Int32) -> Date {
        Date(timeIntervalSince1970: sqlite3_column_double(row, index))
    }

    private static func event(_ row: OpaquePointer) -> JournalEvent? {
        guard let id = text(row, 0), let kind = text(row, 1).flatMap(EventKind.init) else { return nil }
        let colCount = sqlite3_column_count(row)
        let meta = colCount > 9 ? text(row, 9) : nil
        let deviceID = colCount > 10 ? text(row, 10) : nil
        let deviceName = colCount > 11 ? text(row, 11) : nil
        return JournalEvent(id: id, kind: kind, start: date(row, 2), end: date(row, 3),
                            bundleID: text(row, 4) ?? "", appName: text(row, 5) ?? "",
                            window: text(row, 6) ?? "", body: text(row, 7) ?? "",
                            sessionID: text(row, 8), meta: meta,
                            deviceID: deviceID, deviceName: deviceName)
    }

    private static func report(_ row: OpaquePointer) -> StoredReport? {
        guard let kind = text(row, 1).flatMap(ReportKind.init),
              let state = text(row, 4).flatMap(ReportState.init) else { return nil }
        let content = text(row, 6).flatMap { try? JSONDecoder().decode(ReportContent.self, from: Data($0.utf8)) }
        return StoredReport(period: .init(kind: kind, start: date(row, 2), end: date(row, 3),
                                          isManual: text(row, 0)?.hasPrefix("manual:") == true),
                            state: state, content: content, nextAttempt: date(row, 5))
    }
}
