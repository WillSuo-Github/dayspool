import Foundation

enum EventKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case activity, edit, ocr, file

    var id: String { rawValue }

    var title: String {
        switch self {
        case .activity: "App Activity"
        case .edit: "Text Edit"
        case .ocr: "Screen Text"
        case .file: "File Activity"
        }
    }

    var shortTitle: String {
        switch self {
        case .activity: "Apps"
        case .edit: "Text"
        case .ocr: "OCR"
        case .file: "Files"
        }
    }

    var icon: String {
        switch self {
        case .activity: "macwindow"
        case .edit: "character.cursor.ibeam"
        case .ocr: "text.viewfinder"
        case .file: "doc.badge.clock"
        }
    }
}

struct StructuredOCR: Codable, Equatable, Sendable {
    let version: Int
    let header: [String]
    let sidebar: [String]
    let main: [String]
    let secondary: [String]

    init(version: Int = 1, header: [String] = [], sidebar: [String] = [],
         main: [String] = [], secondary: [String] = []) {
        self.version = version
        self.header = header
        self.sidebar = sidebar
        self.main = main
        self.secondary = secondary
    }

    var isEmpty: Bool {
        header.isEmpty && sidebar.isEmpty && main.isEmpty && secondary.isEmpty
    }

    /// Primary readable content for previews and copy actions.
    var primaryText: String {
        var parts: [String] = []
        if !main.isEmpty { parts.append(main.joined(separator: "\n")) }
        if !secondary.isEmpty { parts.append(secondary.joined(separator: "\n")) }
        if !parts.isEmpty { return parts.joined(separator: "\n\n") }
        let fallback = [header, sidebar].flatMap { $0 }
        return fallback.joined(separator: "\n")
    }

    /// Search- and display-friendly text stored in `events.body`.
    /// Main workspace content always leads so previews and searches prioritize real signal.
    var searchableBody: String {
        var sections: [String] = []
        if !main.isEmpty { sections.append(main.joined(separator: "\n")) }
        if !secondary.isEmpty { sections.append(secondary.joined(separator: "\n")) }
        if !header.isEmpty {
            let line = header.joined(separator: " · ")
            if !line.isEmpty { sections.append(line) }
        }
        if !sidebar.isEmpty {
            let text = sidebar.joined(separator: "\n")
            sections.append(sections.isEmpty ? text : "[Sidebar]\n" + text)
        }
        return String(sections.joined(separator: "\n\n").prefix(8_000))
    }

    /// Focused evidence string for AI reports — prioritizes main content and excludes sidebar chrome when main exists.
    var reportSummaryText: String {
        var parts: [String] = []
        if !main.isEmpty { parts.append(main.joined(separator: "\n")) }
        if !secondary.isEmpty { parts.append(secondary.joined(separator: "\n")) }
        if parts.isEmpty, !header.isEmpty { parts.append(header.joined(separator: " · ")) }
        if parts.isEmpty, !sidebar.isEmpty { parts.append(sidebar.joined(separator: "\n")) }
        return parts.joined(separator: "\n")
    }

    /// Stable key for deduplicating consecutive snapshots without triggering on sidebar badge churn.
    var contentDedupeKey: String {
        let base = !main.isEmpty ? main.joined(separator: "\n") : searchableBody
        return base.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func encodedJSON() -> String? {
        guard !isEmpty else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    static func decode(from json: String?) -> StructuredOCR? {
        guard let json, !json.isEmpty else { return nil }
        return try? JSONDecoder().decode(StructuredOCR.self, from: Data(json.utf8))
    }
}

struct JournalEvent: Identifiable, Equatable, Sendable {
    let id: String
    let kind: EventKind
    let start: Date
    var end: Date
    let bundleID: String
    let appName: String
    var window: String
    let body: String
    let sessionID: String?
    let meta: String?
    let deviceID: String?
    let deviceName: String?

    init(id: String = UUID().uuidString, kind: EventKind, start: Date, end: Date? = nil,
         bundleID: String, appName: String, window: String = "", body: String = "",
         sessionID: String? = nil, meta: String? = nil,
         deviceID: String? = nil, deviceName: String? = nil) {
        self.id = id
        self.kind = kind
        self.start = start
        self.end = end ?? start
        self.bundleID = bundleID
        self.appName = appName
        self.window = window
        self.body = body
        self.sessionID = sessionID
        self.meta = meta
        self.deviceID = deviceID
        self.deviceName = deviceName
    }

    var duration: TimeInterval {
        max(0, end.timeIntervalSince(start))
    }

    var structuredOCR: StructuredOCR? {
        guard kind == .ocr else { return nil }
        return StructuredOCR.decode(from: meta)
    }
}

struct AppUsageSummary: Identifiable, Equatable, Sendable {
    let bundleID: String
    let appName: String
    let duration: TimeInterval
    let sessionCount: Int

    var id: String { bundleID.isEmpty ? appName : bundleID }
}

struct HourlyActivityBucket: Identifiable, Equatable, Sendable {
    let hour: Int
    let activeSeconds: TimeInterval
    let topAppName: String?
    let topBundleID: String?

    var id: Int { hour }
    var activeMinutes: Double { activeSeconds / 60.0 }
}

struct DaySummary: Equatable, Sendable {
    let dayStart: Date
    let totalActiveSeconds: TimeInterval
    let appUsage: [AppUsageSummary]
    let hourlyActivity: [HourlyActivityBucket]
    let counts: [EventKind: Int]

    static func empty(for dayStart: Date = Date()) -> DaySummary {
        DaySummary(
            dayStart: dayStart,
            totalActiveSeconds: 0,
            appUsage: [],
            hourlyActivity: (0..<24).map { HourlyActivityBucket(hour: $0, activeSeconds: 0, topAppName: nil, topBundleID: nil) },
            counts: [:]
        )
    }

    var activityCount: Int { counts[.activity] ?? 0 }
    var editCount: Int { counts[.edit] ?? 0 }
    var ocrCount: Int { counts[.ocr] ?? 0 }
    var fileCount: Int { counts[.file] ?? 0 }
    var totalEventCount: Int { counts.values.reduce(0, +) }
}

struct DatabaseStats: Equatable, Sendable {
    let counts: [EventKind: Int]
    let totalReports: Int
    let readyReports: Int
    let fileSizeBytes: Int64
    let filePath: String?

    static let empty = DatabaseStats(counts: [:], totalReports: 0, readyReports: 0, fileSizeBytes: 0, filePath: nil)

    var totalEvents: Int { counts.values.reduce(0, +) }
}

enum TextEdit {
    /// Treat a changed control as text evidence, not proof of physical keystrokes.
    static func inserted(from old: String, to new: String) -> String? {
        guard old != new else { return nil }
        let prefix = zip(old, new).prefix(while: { $0 == $1 }).count
        let oldTail = old.dropFirst(prefix), newTail = new.dropFirst(prefix)
        let suffix = zip(oldTail.reversed(), newTail.reversed()).prefix(while: { $0 == $1 }).count
        let change = newTail.dropLast(suffix)
        return change.isEmpty ? nil : String(change.prefix(8_000))
    }
}

/// Tracks continuous edits in a single focused text control so long sentences,
/// IME compositions (e.g. Chinese Pinyin), and corrections update one cohesive
/// record in-place instead of being chopped mid-word.
struct TextDraftBuffer {
    enum Action: Equatable {
        case none
        case upsert(existingID: String?, body: String, at: Date, finalized: Bool)
    }

    private(set) var baseline: String = ""
    private(set) var lastSeen: String = ""
    private(set) var lastRaw: String = ""
    private(set) var lastEdit: Date?
    private(set) var lastCommit: Date?
    private(set) var lastCommittedBody: String?
    var activeEditID: String?

    private let pauseCommitInterval: TimeInterval
    private let imeGraceInterval: TimeInterval
    private let checkpointInterval: TimeInterval
    private let sessionSplitInterval: TimeInterval

    init(pauseCommitInterval: TimeInterval = 2.5,
         imeGraceInterval: TimeInterval = 4.5,
         checkpointInterval: TimeInterval = 15.0,
         sessionSplitInterval: TimeInterval = 60.0) {
        self.pauseCommitInterval = pauseCommitInterval
        self.imeGraceInterval = imeGraceInterval
        self.checkpointInterval = checkpointInterval
        self.sessionSplitInterval = sessionSplitInterval
    }

    mutating func reset(to text: String) {
        baseline = text
        lastSeen = text
        lastRaw = text
        lastEdit = nil
        lastCommit = nil
        lastCommittedBody = nil
        activeEditID = nil
    }

    /// Returns true when the draft has content (either uncommitted or already linked to an active DB row).
    var hasActiveContent: Bool {
        activeEditID != nil || (lastEdit != nil && lastSeen != baseline)
    }

    /// Returns true when `newText` looks like a continuation of the active draft
    /// (for example when Electron/Chromium re-creates an AXUIElement mid-sentence,
    /// or when the user copies text from elsewhere and pastes it back into the same draft).
    func isContinuation(of newText: String) -> Bool {
        let prev = lastSeen.trimmingCharacters(in: .whitespacesAndNewlines)
        let curr = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prev.isEmpty, !curr.isEmpty else { return false }
        if curr.hasPrefix(prev) || prev.hasPrefix(curr) { return true }
        let shared = zip(prev, curr).prefix(while: { $0 == $1 }).count
        return shared >= 4
    }

    /// Detects cancelled pure-lowercase ASCII Pinyin stubs cleared via Escape/Backspace
    /// (e.g. "buchu", "haole", "gangcai", "women", "woxianza") without pressing Return.
    static func looksLikeCancelledPinyinStub(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count >= 2, trimmed.count <= 12 else { return false }
        return trimmed.allSatisfy { $0.isASCII && $0.isLowercase }
    }

    /// Defense-in-depth for Electron/web editors that don't expose AXMarkedTextRange:
    /// detects trailing lowercase Pinyin fragments immediately after Chinese characters
    /// (e.g. "让用户能yi mu", "没有c", "换成 bwo").
    static func looksLikePendingIME(_ text: String) -> Bool {
        guard let last = text.last, last.isASCII && last.isLowercase else { return false }
        var asciiTail = 0
        var idx = text.endIndex
        while idx > text.startIndex {
            let prev = text.index(before: idx)
            let ch = text[prev]
            if ch.isASCII && (ch.isLowercase || ch == " " || ch == "'") {
                asciiTail += 1
                if asciiTail > 16 { return false }
                idx = prev
            } else {
                // Trigger only if the trailing lowercase ASCII immediately follows a CJK ideograph.
                return ch.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            }
        }
        return false
    }

    mutating func observe(text: String, rawText: String? = nil, now: Date, isComposing: Bool, sentTrigger: Bool = false) -> Action {
        let raw = rawText ?? text
        let trimmedNew = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedPrev = lastSeen.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedRawPrev = lastRaw.trimmingCharacters(in: .whitespacesAndNewlines)

        // Detect chat/form submission where a non-trivial input clears to "" or "\n" (Lexical/ProseMirror) in one step.
        if trimmedNew.isEmpty && (!trimmedPrev.isEmpty || !trimmedRawPrev.isEmpty) {
            // If user accepted the #1 CJK inline candidate and immediately pressed Enter before AX cleared marked text,
            // recover the clean CJK suffix from lastRaw (while never recovering trailing ASCII Pinyin).
            let bestFinal: String
            if lastRaw.count > lastSeen.count,
               lastRaw.hasPrefix(lastSeen),
               !Self.looksLikePendingIME(lastRaw) {
                bestFinal = lastRaw
            } else {
                bestFinal = lastSeen
            }
            let trimmedFinal = bestFinal.trimmingCharacters(in: .whitespacesAndNewlines)
            let hadDraft = activeEditID != nil
            let isCancelledPinyin = !sentTrigger && !hadDraft && Self.looksLikeCancelledPinyinStub(trimmedFinal)
            let shouldCommitFinal = trimmedFinal.count >= 2 && bestFinal != baseline && !isCancelledPinyin
            let result: Action
            if shouldCommitFinal {
                result = buildUpsert(targetText: bestFinal, at: lastEdit ?? now, finalized: true)
            } else {
                result = .none
            }
            if shouldCommitFinal || hadDraft || isCancelledPinyin {
                reset(to: text)
                return result
            }
            // Single character backspaced to empty: stay on current clean baseline.
            lastSeen = text
            lastRaw = raw
            lastEdit = nil
            return .none
        }

        lastRaw = raw
        let suspectedIME = isComposing || Self.looksLikePendingIME(text)

        if text != lastSeen {
            lastSeen = text
            lastEdit = now
            // Never slice mid-IME-composition; otherwise checkpoint periodically in-place.
            if !suspectedIME, let lastCommit, now.timeIntervalSince(lastCommit) >= checkpointInterval {
                return buildUpsert(targetText: lastSeen, at: now, finalized: false)
            }
            if !suspectedIME, lastCommit == nil, activeEditID == nil {
                // Record start of this editing burst so checkpoint can fire after checkpointInterval.
                lastCommit = now
            }
            return .none
        }

        // Text unchanged since last poll: check pause / session-split timers.
        guard let editTime = lastEdit else { return .none }
        let idle = now.timeIntervalSince(editTime)

        if idle >= sessionSplitInterval && !isComposing {
            let result = buildUpsert(targetText: lastSeen, at: editTime, finalized: true)
            reset(to: lastSeen)
            return result
        }

        let requiredPause = Self.looksLikePendingIME(lastSeen) ? max(pauseCommitInterval, imeGraceInterval) : pauseCommitInterval
        if idle >= requiredPause && !isComposing {
            return buildUpsert(targetText: lastSeen, at: editTime, finalized: false)
        }

        return .none
    }

    mutating func finalize(now: Date) -> Action {
        let result = lastEdit != nil ? buildUpsert(targetText: lastSeen, at: lastEdit ?? now, finalized: true) : .none
        reset(to: lastSeen)
        return result
    }

    private mutating func buildUpsert(targetText: String, at date: Date, finalized: Bool) -> Action {
        guard let added = TextEdit.inserted(from: baseline, to: targetText),
              !added.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .none
        }
        if added == lastCommittedBody, activeEditID != nil {
            return .none
        }
        lastCommittedBody = added
        lastCommit = date
        return .upsert(existingID: activeEditID, body: added, at: date, finalized: finalized)
    }
}

enum FastStringMatch {
    /// Lock-free UTF-8 substring check on already-lowercased strings.
    /// Avoids Foundation's `localizedCaseInsensitiveContains`, which acquires a global
    /// `LocaleCache` `os_unfair_lock` and invokes full ICU collation on every call.
    @inline(__always)
    static func utf8Contains(lowercasedHaystack haystack: String, lowercasedNeedleUTF8 needle: [UInt8]) -> Bool {
        let needleCount = needle.count
        guard needleCount > 0, haystack.utf8.count >= needleCount else { return false }
        var copy = haystack
        return copy.withUTF8 { hBuf in
            guard let hPtr = hBuf.baseAddress, hBuf.count >= needleCount else { return false }
            return needle.withUnsafeBufferPointer { nBuf in
                guard let nPtr = nBuf.baseAddress else { return false }
                return memmem(hPtr, hBuf.count, nPtr, needleCount) != nil
            }
        }
    }

    @inline(__always)
    static func utf8Equals(_ haystack: UnsafeBufferPointer<UInt8>, needle: [UInt8]) -> Bool {
        guard haystack.count == needle.count else { return false }
        if haystack.isEmpty { return true }
        guard let hPtr = haystack.baseAddress else { return false }
        return needle.withUnsafeBufferPointer { nBuf in
            guard let nPtr = nBuf.baseAddress else { return false }
            return memcmp(hPtr, nPtr, haystack.count) == 0
        }
    }

    @inline(__always)
    static func utf8Contains(_ haystack: UnsafeBufferPointer<UInt8>, needle: [UInt8]) -> Bool {
        let needleCount = needle.count
        guard needleCount > 0, haystack.count >= needleCount, let hPtr = haystack.baseAddress else { return false }
        return needle.withUnsafeBufferPointer { nBuf in
            guard let nPtr = nBuf.baseAddress else { return false }
            return memmem(hPtr, haystack.count, nPtr, needleCount) != nil
        }
    }

    @inline(__always)
    static func utf8Contains(lowercasedHaystack haystack: String, lowercasedNeedle needle: String) -> Bool {
        let needleCount = needle.utf8.count
        guard needleCount > 0, haystack.utf8.count >= needleCount else { return false }
        var hCopy = haystack
        var nCopy = needle
        return hCopy.withUTF8 { hBuf in
            guard let hPtr = hBuf.baseAddress, hBuf.count >= needleCount else { return false }
            return nCopy.withUTF8 { nBuf in
                guard let nPtr = nBuf.baseAddress else { return false }
                return memmem(hPtr, hBuf.count, nPtr, needleCount) != nil
            }
        }
    }

    @inline(__always)
    static func containsCaseInsensitive(_ haystack: String, _ needle: String) -> Bool {
        guard !haystack.isEmpty, !needle.isEmpty else { return false }
        return utf8Contains(lowercasedHaystack: haystack.lowercased(), lowercasedNeedle: needle.lowercased())
    }

    @inline(__always)
    static func containsAnyCaseInsensitive(_ haystack: String, lowercasedNeedlesUTF8 needles: [[UInt8]]) -> Bool {
        guard !haystack.isEmpty else { return false }
        var lowered = haystack.lowercased()
        return lowered.withUTF8 { hBuf in
            guard let hPtr = hBuf.baseAddress else { return false }
            let hCount = hBuf.count
            for needle in needles {
                let nCount = needle.count
                guard nCount > 0, hCount >= nCount else { continue }
                let found = needle.withUnsafeBufferPointer { nBuf -> Bool in
                    guard let nPtr = nBuf.baseAddress else { return false }
                    return memmem(hPtr, hCount, nPtr, nCount) != nil
                }
                if found { return true }
            }
            return false
        }
    }
}

enum ContentPolicy {
    private static let blocked = Set([
        "com.apple.Passwords", "com.apple.keychainaccess", "com.agilebits.onepassword7",
        "com.1password.1password", "com.bitwarden.desktop", "com.apple.SecurityAgent",
        "com.apple.loginwindow", "com.apple.systempreferences", "com.apple.systemuiserver"
    ].map { $0.lowercased() })

    private static let privateTitleNeedles: [[UInt8]] = [
        "incognito", "private browsing", "private window", "inprivate", "无痕", "隐私浏览", "私密浏览"
    ].map { Array($0.utf8) }

    static func excludes(_ bundleID: String) -> Bool {
        let value = bundleID.lowercased()
        return blocked.contains(value) || value.contains("1password") || value.contains("bitwarden") ||
            value.contains("keepass") || value.contains("keychain") || value.contains("dashlane")
    }

    static func isPrivateTitle(_ title: String) -> Bool {
        FastStringMatch.containsAnyCaseInsensitive(title, lowercasedNeedlesUTF8: privateTitleNeedles)
    }
}
