import CryptoKit
import Foundation

// MARK: - Activity Sample (Lightweight SQLite Projection)

struct ActivitySample: Equatable, Sendable {
    let start: Date
    let end: Date
    let bundleID: String
    let appName: String
    let window: String
    let contextHint: String?

    init(start: Date, end: Date, bundleID: String, appName: String, window: String, contextHint: String? = nil) {
        self.start = start
        self.end = end
        self.bundleID = bundleID
        self.appName = appName
        self.window = window
        self.contextHint = contextHint
    }

    func clampedDuration(in interval: DateInterval) -> TimeInterval {
        let s = max(start, interval.start)
        let e = min(max(end, start), interval.end)
        return max(0, e.timeIntervalSince(s))
    }
}

// MARK: - Custom Tags, Rules, Overrides & Memories

struct ActivityTag: Codable, Equatable, Identifiable, Hashable, Sendable {
    let id: String
    var name: String
    var colorName: String
    var icon: String
    var category: ReportContent.Category
    var sortOrder: Int
    var updatedAt: Date

    init(id: String, name: String, colorName: String = "blue", icon: String = "tag.fill",
         category: ReportContent.Category = .other, sortOrder: Int = 0, updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.colorName = colorName
        self.icon = icon
        self.category = category
        self.sortOrder = sortOrder
        self.updatedAt = updatedAt
    }

    static let availableColors: [String] = ["blue", "indigo", "teal", "orange", "green", "rose", "purple", "gray"]

    static let defaults: [ActivityTag] = {
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        return [
            ActivityTag(id: "work", name: "Work", colorName: "blue", icon: "briefcase.fill", category: .work, sortOrder: 0, updatedAt: baseDate),
            ActivityTag(id: "side-product", name: "Side · Product", colorName: "indigo", icon: "hammer.fill", category: .personal, sortOrder: 1, updatedAt: baseDate),
            ActivityTag(id: "side-growth", name: "Side · Growth", colorName: "teal", icon: "chart.line.uptrend.xyaxis", category: .personal, sortOrder: 2, updatedAt: baseDate),
            ActivityTag(id: "invest", name: "Invest", colorName: "orange", icon: "banknote.fill", category: .personal, sortOrder: 3, updatedAt: baseDate),
            ActivityTag(id: "life", name: "Life", colorName: "green", icon: "house.fill", category: .personal, sortOrder: 4, updatedAt: baseDate),
            ActivityTag(id: "consume", name: "Consume", colorName: "rose", icon: "play.circle.fill", category: .other, sortOrder: 5, updatedAt: baseDate),
            ActivityTag(id: "learning", name: "Learning", colorName: "purple", icon: "book.fill", category: .personal, sortOrder: 6, updatedAt: baseDate)
        ]
    }()
}

struct ClassificationRule: Codable, Equatable, Identifiable, Sendable {
    enum MatchType: String, Codable, CaseIterable, Sendable {
        case windowContains
        case bundleEquals
        case appContains
        case windowRegex
        case projectContains

        var title: String {
            switch self {
            case .windowContains: "Window contains"
            case .bundleEquals: "Bundle ID equals"
            case .appContains: "App contains"
            case .windowRegex: "Window regex"
            case .projectContains: "Project contains"
            }
        }
    }

    let id: String
    var tagID: String
    var matchType: MatchType
    var pattern: String
    var bundleFilter: String?
    var priority: Int
    var note: String?
    var createdAt: Date
    var updatedAt: Date

    init(id: String = UUID().uuidString.lowercased(),
         tagID: String,
         matchType: MatchType = .windowContains,
         pattern: String,
         bundleFilter: String? = nil,
         priority: Int? = nil,
         note: String? = nil,
         createdAt: Date = Date(),
         updatedAt: Date = Date()) {
        self.id = id
        self.tagID = tagID
        self.matchType = matchType
        self.pattern = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanFilter = bundleFilter?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.bundleFilter = (cleanFilter?.isEmpty == false) ? cleanFilter : nil
        if let priority {
            self.priority = priority
        } else {
            switch matchType {
            case .windowRegex: self.priority = 130
            case .projectContains: self.priority = (self.bundleFilter != nil) ? 125 : 110
            case .windowContains: self.priority = (self.bundleFilter != nil) ? 120 : 100
            case .bundleEquals: self.priority = 65
            case .appContains: self.priority = 60
            }
        }
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.note = (cleanNote?.isEmpty == false) ? cleanNote : nil
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    func matchScore(bundleID: String, appName: String, window: String, contextHint: String? = nil) -> Int? {
        let pat = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pat.isEmpty else { return nil }
        let patLower = pat.lowercased()
        let patUTF8 = Array(patLower.utf8)
        let bundleLower = bundleID.lowercased()
        if let filter = bundleFilter?.trimmingCharacters(in: .whitespacesAndNewlines), !filter.isEmpty {
            let filterLower = filter.lowercased()
            let bundleMatches = bundleLower == filterLower
                || FastStringMatch.utf8Contains(lowercasedHaystack: bundleLower, lowercasedNeedle: filterLower)
            guard bundleMatches else { return nil }
        }
        let matched: Bool
        switch matchType {
        case .windowContains:
            matched = (!window.isEmpty && FastStringMatch.utf8Contains(lowercasedHaystack: window.lowercased(), lowercasedNeedleUTF8: patUTF8))
                || (bundleFilter == nil && !appName.isEmpty && FastStringMatch.utf8Contains(lowercasedHaystack: appName.lowercased(), lowercasedNeedleUTF8: patUTF8))
                || (contextHint.map { !$0.isEmpty && FastStringMatch.utf8Contains(lowercasedHaystack: $0.lowercased(), lowercasedNeedleUTF8: patUTF8) } ?? false)
        case .bundleEquals:
            matched = bundleLower == patLower
        case .appContains:
            matched = !appName.isEmpty && FastStringMatch.utf8Contains(lowercasedHaystack: appName.lowercased(), lowercasedNeedleUTF8: patUTF8)
        case .windowRegex:
            let haystack = window.isEmpty ? (contextHint ?? "") : window
            if haystack.isEmpty {
                matched = false
            } else if let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) {
                let range = NSRange(haystack.startIndex..<haystack.endIndex, in: haystack)
                matched = regex.firstMatch(in: haystack, range: range) != nil
            } else {
                matched = false
            }
        case .projectContains:
            let subject = ActivitySubjectExtractor.extract(bundleID: bundleID, appName: appName, window: window)
            matched = FastStringMatch.utf8Contains(lowercasedHaystack: subject.displayName.lowercased(), lowercasedNeedleUTF8: patUTF8)
                || FastStringMatch.utf8Contains(lowercasedHaystack: window.lowercased(), lowercasedNeedleUTF8: patUTF8)
                || FastStringMatch.utf8Contains(lowercasedHaystack: appName.lowercased(), lowercasedNeedleUTF8: patUTF8)
                || (contextHint.map { !$0.isEmpty && FastStringMatch.utf8Contains(lowercasedHaystack: $0.lowercased(), lowercasedNeedleUTF8: patUTF8) } ?? false)
        }
        guard matched else { return nil }
        return priority * 1000 + min(pat.count, 500)
    }

    func matchesReportText(project: String, update: String) -> Int? {
        let pat = pattern.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !pat.isEmpty else { return nil }
        switch matchType {
        case .bundleEquals:
            return nil
        case .windowRegex:
            guard let regex = try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]) else { return nil }
            let projRange = NSRange(project.startIndex..<project.endIndex, in: project)
            if regex.firstMatch(in: project, range: projRange) != nil {
                return priority * 1000 + 200 + min(pat.count, 300)
            }
            let updRange = NSRange(update.startIndex..<update.endIndex, in: update)
            if regex.firstMatch(in: update, range: updRange) != nil {
                return priority * 1000 + min(pat.count, 300)
            }
            return nil
        case .windowContains, .projectContains, .appContains:
            let patUTF8 = Array(pat.lowercased().utf8)
            if FastStringMatch.utf8Contains(lowercasedHaystack: project.lowercased(), lowercasedNeedleUTF8: patUTF8) {
                return priority * 1000 + 200 + min(pat.count, 300)
            }
            if FastStringMatch.utf8Contains(lowercasedHaystack: update.lowercased(), lowercasedNeedleUTF8: patUTF8) {
                return priority * 1000 + min(pat.count, 300)
            }
            return nil
        }
    }
}

struct TimeBlockOverride: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var start: Date
    var end: Date
    var bundleID: String
    var tagID: String
    var note: String?
    var updatedAt: Date

    init(id: String = UUID().uuidString.lowercased(),
         start: Date,
         end: Date,
         bundleID: String = "",
         tagID: String,
         note: String? = nil,
         updatedAt: Date = Date()) {
        self.id = id
        self.start = start
        self.end = max(start, end)
        self.bundleID = bundleID
        self.tagID = tagID
        let cleanNote = note?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.note = (cleanNote?.isEmpty == false) ? cleanNote : nil
        self.updatedAt = updatedAt
    }

    func matches(sample: ActivitySample) -> Bool {
        guard start < sample.end && end > sample.start else { return false }
        if !bundleID.isEmpty && sample.bundleID.caseInsensitiveCompare(bundleID) != .orderedSame {
            return false
        }
        return true
    }
}

struct AssistantMemoryNote: Codable, Equatable, Identifiable, Sendable {
    let id: String
    var text: String
    var createdAt: Date
    var updatedAt: Date

    init(id: String = UUID().uuidString.lowercased(), text: String, createdAt: Date = Date(), updatedAt: Date = Date()) {
        self.id = id
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

// MARK: - Unified, E2EE-Syncable Time Audit Config

struct TimeAuditConfig: Codable, Equatable, Sendable {
    var version: Int
    var updatedAt: Date
    var tags: [ActivityTag]
    var rules: [ClassificationRule]
    var overrides: [TimeBlockOverride]
    var memories: [AssistantMemoryNote]
    var dismissedKeys: [String: Date]
    var deletedIDs: [String: Date]
    /// Synced device ID of the sole Mac responsible for scheduled automatic Daily/Weekly summaries (`nil` = Off).
    /// Only authoritative when `summaryHostUpdatedAt != nil`.
    var summaryHostDeviceID: String?
    var summaryHostUpdatedAt: Date?
    /// Synced report language (`"Auto"`, `"English"`, `"Simplified Chinese"`, `"Traditional Chinese"`).
    var reportLanguage: String?
    var reportLanguageUpdatedAt: Date?

    static func defaultConfig() -> TimeAuditConfig {
        TimeAuditConfig(
            version: 1,
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000),
            tags: ActivityTag.defaults,
            rules: [],
            overrides: [],
            memories: [],
            dismissedKeys: [:],
            deletedIDs: [:],
            summaryHostDeviceID: nil,
            summaryHostUpdatedAt: nil,
            reportLanguage: nil,
            reportLanguageUpdatedAt: nil
        )
    }

    init(version: Int = 1,
         updatedAt: Date = Date(),
         tags: [ActivityTag] = ActivityTag.defaults,
         rules: [ClassificationRule] = [],
         overrides: [TimeBlockOverride] = [],
         memories: [AssistantMemoryNote] = [],
         dismissedKeys: [String: Date] = [:],
         deletedIDs: [String: Date] = [:],
         summaryHostDeviceID: String? = nil,
         summaryHostUpdatedAt: Date? = nil,
         reportLanguage: String? = nil,
         reportLanguageUpdatedAt: Date? = nil) {
        self.version = version
        self.updatedAt = updatedAt
        self.tags = tags
        self.rules = rules
        self.overrides = overrides
        self.memories = memories
        self.dismissedKeys = dismissedKeys
        self.deletedIDs = deletedIDs
        self.summaryHostDeviceID = summaryHostDeviceID
        self.summaryHostUpdatedAt = summaryHostUpdatedAt
        self.reportLanguage = reportLanguage
        self.reportLanguageUpdatedAt = reportLanguageUpdatedAt
    }

    var hasSyncableState: Bool {
        !rules.isEmpty
            || !overrides.isEmpty
            || !memories.isEmpty
            || !dismissedKeys.isEmpty
            || !deletedIDs.isEmpty
            || tags != ActivityTag.defaults
            || summaryHostUpdatedAt != nil
            || reportLanguageUpdatedAt != nil
    }

    var sortedTags: [ActivityTag] {
        tags.sorted { lhs, rhs in
            if lhs.sortOrder != rhs.sortOrder { return lhs.sortOrder < rhs.sortOrder }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    func tag(forID id: String?) -> ActivityTag? {
        guard let id, !id.isEmpty else { return nil }
        return tags.first { $0.id == id }
    }

    func tag(matchingNameOrID query: String) -> ActivityTag? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return nil }
        if let exactID = tags.first(where: { $0.id.lowercased() == q }) { return exactID }
        if let exactName = tags.first(where: { $0.name.lowercased() == q }) { return exactName }
        return tags.first(where: { $0.name.lowercased().contains(q) || q.contains($0.name.lowercased()) })
    }

    func classify(sample: ActivitySample, legacyRules: ProjectCategoryRules = .empty) -> ActivityTag? {
        // 1. Explicit time-block overrides (e.g. annotated black-box WeChat/ChatGPT blocks)
        if let override = overrides
            .filter({ $0.matches(sample: sample) })
            .sorted(by: { $0.updatedAt > $1.updatedAt })
            .first,
           let tag = tag(forID: override.tagID) {
            return tag
        }

        // 2. Deterministic rules (highest priority + longest pattern wins)
        var bestRule: (rule: ClassificationRule, score: Int)?
        for rule in rules {
            guard let score = rule.matchScore(
                bundleID: sample.bundleID,
                appName: sample.appName,
                window: sample.window,
                contextHint: sample.contextHint
            ) else {
                continue
            }
            if bestRule == nil || score > bestRule!.score {
                bestRule = (rule, score)
            }
        }
        if let best = bestRule, let tag = tag(forID: best.rule.tagID) {
            return tag
        }

        // 3. Fallback to legacy Work / Personal keyword lists if configured
        if !legacyRules.isEmpty {
            let cat = legacyRules.classify(project: sample.window, update: sample.appName, fallback: .other)
            if cat == .work {
                return tags.first { $0.category == .work }
            }
            if cat == .personal {
                return tags.first { $0.id == "side-product" } ?? tags.first { $0.category == .personal }
            }
        }
        return nil
    }

    func classifyReportItem(project: String, update: String, explicitTagID: String? = nil,
                            legacyRules: ProjectCategoryRules = .empty) -> ActivityTag? {
        if let explicitTagID, let tag = tag(forID: explicitTagID) {
            return tag
        }
        var bestRule: (rule: ClassificationRule, score: Int)?
        for rule in rules {
            guard let score = rule.matchesReportText(project: project, update: update) else { continue }
            if bestRule == nil || score > bestRule!.score {
                bestRule = (rule, score)
            }
        }
        if let best = bestRule, let tag = tag(forID: best.rule.tagID) {
            return tag
        }
        if !legacyRules.isEmpty {
            let cat = legacyRules.classify(project: project, update: update, fallback: .other)
            if cat == .work { return tags.first { $0.category == .work } }
            if cat == .personal { return tags.first { $0.id == "side-product" } ?? tags.first { $0.category == .personal } }
        }
        return nil
    }

    func effectiveCategory(for item: ReportContent.Item, legacyRules: ProjectCategoryRules = .empty) -> ReportContent.Category {
        if let matchedTag = classifyReportItem(project: item.project, update: item.update, explicitTagID: item.tagID, legacyRules: legacyRules) {
            return matchedTag.category
        }
        return legacyRules.classify(project: item.project, update: item.update, fallback: item.category)
    }

    /// Generates concise, structured guidance for Daily & Weekly report prompts.
    func promptGuidance(legacyRules: ProjectCategoryRules = .empty) -> String? {
        var sections: [String] = []

        if !sortedTags.isEmpty {
            let tagLines = sortedTags.map { tag -> String in
                let matchingPatterns = rules
                    .filter { $0.tagID == tag.id }
                    .map(\.pattern)
                    .prefix(12)
                let suffix = matchingPatterns.isEmpty ? "" : " — patterns: \(matchingPatterns.joined(separator: ", "))"
                return "- `tagID=\(tag.id)` (\(tag.name), category=\(tag.category.rawValue))\(suffix)"
            }
            sections.append("User's Time Tags & Classification Rules:\n" + tagLines.joined(separator: "\n"))
        }

        if let legacy = legacyRules.promptGuidance {
            sections.append("Additional Category Keywords:\n" + legacy)
        }

        if !memories.isEmpty {
            let memLines = memories.prefix(20).map { "- \($0.text)" }
            sections.append("User-Confirmed Preferences & Boundaries (MUST respect):\n" + memLines.joined(separator: "\n"))
        }

        return sections.isEmpty ? nil : sections.joined(separator: "\n\n")
    }

    /// Conflict-free LWW merge across synced Macs.
    func merged(with remote: TimeAuditConfig) -> TimeAuditConfig {
        var combinedDeleted = deletedIDs
        for (id, date) in remote.deletedIDs {
            if let existing = combinedDeleted[id] {
                combinedDeleted[id] = max(existing, date)
            } else {
                combinedDeleted[id] = date
            }
        }

        func mergeEntities<T: Identifiable>(_ localList: [T], _ remoteList: [T], updatedAt: (T) -> Date) -> [T] where T.ID == String {
            var map: [String: T] = [:]
            for item in localList { map[item.id] = item }
            for item in remoteList {
                if let existing = map[item.id] {
                    if updatedAt(item) > updatedAt(existing) {
                        map[item.id] = item
                    }
                } else {
                    map[item.id] = item
                }
            }
            return map.values.filter { item in
                if let deleted = combinedDeleted[item.id], deleted >= updatedAt(item) {
                    return false
                }
                return true
            }
        }

        let mergedTags = mergeEntities(tags, remote.tags, updatedAt: \.updatedAt)
            .sorted { $0.sortOrder != $1.sortOrder ? $0.sortOrder < $1.sortOrder : $0.id < $1.id }
        let mergedRules = mergeEntities(rules, remote.rules, updatedAt: \.updatedAt)
            .sorted { $0.createdAt < $1.createdAt }
        let mergedOverrides = mergeEntities(overrides, remote.overrides, updatedAt: \.updatedAt)
            .sorted { $0.start > $1.start }
        let mergedMemories = mergeEntities(memories, remote.memories, updatedAt: \.updatedAt)
            .sorted { $0.createdAt < $1.createdAt }

        var mergedDismissed = dismissedKeys
        for (k, d) in remote.dismissedKeys {
            if let existing = mergedDismissed[k] {
                mergedDismissed[k] = max(existing, d)
            } else {
                mergedDismissed[k] = d
            }
        }

        let mergedHost: (id: String?, updatedAt: Date?) = {
            switch (summaryHostUpdatedAt, remote.summaryHostUpdatedAt) {
            case (let l?, let r?):
                return r > l ? (remote.summaryHostDeviceID, r) : (summaryHostDeviceID, l)
            case (nil, let r?):
                return (remote.summaryHostDeviceID, r)
            case (let l?, nil):
                return (summaryHostDeviceID, l)
            case (nil, nil):
                return (nil, nil)
            }
        }()

        let mergedLanguage: (value: String?, updatedAt: Date?) = {
            switch (reportLanguageUpdatedAt, remote.reportLanguageUpdatedAt) {
            case (let l?, let r?):
                return r > l ? (remote.reportLanguage, r) : (reportLanguage, l)
            case (nil, let r?):
                return (remote.reportLanguage, r)
            case (let l?, nil):
                return (reportLanguage, l)
            case (nil, nil):
                return (nil, nil)
            }
        }()

        return TimeAuditConfig(
            version: max(version, remote.version),
            updatedAt: max(updatedAt, remote.updatedAt),
            tags: mergedTags.isEmpty ? ActivityTag.defaults : mergedTags,
            rules: mergedRules,
            overrides: mergedOverrides,
            memories: mergedMemories,
            dismissedKeys: mergedDismissed,
            deletedIDs: combinedDeleted,
            summaryHostDeviceID: mergedHost.id,
            summaryHostUpdatedAt: mergedHost.updatedAt,
            reportLanguage: mergedLanguage.value,
            reportLanguageUpdatedAt: mergedLanguage.updatedAt
        )
    }

    /// Stable content hash used by SyncEngine to detect changes cleanly.
    func contentHash() -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = (try? encoder.encode(self)) ?? Data()
        let digest = SHA256.hash(data: data)
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - Mutation Helpers

    mutating func upsertRule(_ rule: ClassificationRule) {
        let now = Date()
        let keyPattern = rule.pattern.lowercased()
        let keyFilter = (rule.bundleFilter ?? "").lowercased()
        if let idx = rules.firstIndex(where: {
            $0.matchType == rule.matchType
                && $0.pattern.lowercased() == keyPattern
                && ($0.bundleFilter ?? "").lowercased() == keyFilter
        }) {
            var existing = rules[idx]
            existing.tagID = rule.tagID
            existing.priority = rule.priority
            existing.note = rule.note ?? existing.note
            existing.updatedAt = now
            rules[idx] = existing
            deletedIDs.removeValue(forKey: existing.id)
        } else {
            var copy = rule
            copy.updatedAt = now
            rules.append(copy)
            deletedIDs.removeValue(forKey: copy.id)
        }
        updatedAt = now
    }

    mutating func deleteRule(id: String) {
        let now = Date()
        rules.removeAll { $0.id == id }
        deletedIDs[id] = now
        updatedAt = now
    }

    mutating func removeRules(matchingPattern pattern: String) {
        let now = Date()
        let target = pattern.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !target.isEmpty else { return }
        let removed = rules.filter { $0.pattern.lowercased() == target }
        for item in removed {
            deletedIDs[item.id] = now
        }
        rules.removeAll { $0.pattern.lowercased() == target }
        if !removed.isEmpty { updatedAt = now }
    }

    mutating func upsertTag(_ tag: ActivityTag) {
        let now = Date()
        var copy = tag
        copy.updatedAt = now
        if let idx = tags.firstIndex(where: { $0.id == tag.id }) {
            tags[idx] = copy
        } else {
            copy.sortOrder = (tags.map(\.sortOrder).max() ?? -1) + 1
            tags.append(copy)
        }
        deletedIDs.removeValue(forKey: copy.id)
        updatedAt = now
    }

    mutating func deleteTag(id: String) {
        let now = Date()
        tags.removeAll { $0.id == id }
        deletedIDs[id] = now
        // Remove rules referencing deleted tag
        for rule in rules where rule.tagID == id {
            deletedIDs[rule.id] = now
        }
        rules.removeAll { $0.tagID == id }
        updatedAt = now
    }

    mutating func addOverride(_ override: TimeBlockOverride) {
        let now = Date()
        var copy = override
        copy.updatedAt = now
        overrides.append(copy)
        deletedIDs.removeValue(forKey: copy.id)
        updatedAt = now
    }

    mutating func deleteOverride(id: String) {
        let now = Date()
        overrides.removeAll { $0.id == id }
        deletedIDs[id] = now
        updatedAt = now
    }

    mutating func addMemory(_ text: String) {
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        let now = Date()
        if let idx = memories.firstIndex(where: { $0.text.caseInsensitiveCompare(clean) == .orderedSame }) {
            memories[idx].updatedAt = now
        } else {
            memories.append(AssistantMemoryNote(text: clean, createdAt: now, updatedAt: now))
        }
        updatedAt = now
    }

    mutating func deleteMemory(id: String) {
        let now = Date()
        memories.removeAll { $0.id == id }
        deletedIDs[id] = now
        updatedAt = now
    }

    mutating func dismissClarification(key: String) {
        let now = Date()
        dismissedKeys[key] = now
        updatedAt = now
    }

    /// Migrates legacy Work / Personal comma-separated keyword strings into deterministic rules once.
    mutating func seedFromLegacyKeywordsIfEmpty(_ legacy: ProjectCategoryRules) {
        guard rules.isEmpty, !legacy.isEmpty else { return }
        let now = Date()
        for kw in legacy.workKeywords {
            upsertRule(ClassificationRule(
                tagID: "work",
                matchType: .windowContains,
                pattern: kw,
                note: "Migrated from Work keywords",
                createdAt: now,
                updatedAt: now
            ))
        }
        for kw in legacy.personalKeywords {
            upsertRule(ClassificationRule(
                tagID: "side-product",
                matchType: .windowContains,
                pattern: kw,
                note: "Migrated from Personal keywords",
                createdAt: now,
                updatedAt: now
            ))
        }
    }
}

// MARK: - Subject Extraction & Black-Box Detection

struct ExtractedSubject: Equatable, Sendable {
    let key: String
    let displayName: String
    let suggestedPattern: String
    let suggestedMatchType: ClassificationRule.MatchType
    let suggestedBundleFilter: String?
    let isBlackBox: Bool
}

enum ActivitySubjectExtractor {
    private static let browserBundles: Set<String> = [
        "com.apple.safari",
        "com.google.chrome",
        "company.thebrowser.browser",
        "com.microsoft.edgemac",
        "org.mozilla.firefox",
        "com.brave.browser"
    ]

    private static let genericWindowTitles: Set<String> = [
        "weixin", "wechat", "微信", "chatgpt", "dot",
        "settings", "preferences", "no project", "start page", "new tab", "untitled", "window"
    ]

    /// Multi-purpose apps (browsers, IDEs, Agent hosts, terminals, generic chat/file apps)
    /// must NEVER generate an app-wide `bundleEquals` rule when the window title lacks a project/domain.
    static func isContainerApp(bundleID: String, appName: String) -> Bool {
        let b = bundleID.lowercased()
        let a = appName.lowercased()
        if browserBundles.contains(b) { return true }
        let markers = [
            "t3code", "t3 code", "vscode", "visual studio code", "cursor", "xcode", "zed",
            "terminal", "iterm", "ghostty", "warp", "finder", "preview",
            "openai.chat", "chatgpt", "claude", "xinwechat", "wechat", "weixin"
        ]
        return markers.contains { b.contains($0) || a.contains($0) }
    }

    static func extract(bundleID: String, appName: String, window: String) -> ExtractedSubject {
        let bLower = bundleID.lowercased()
        let aLower = appName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let wTrim = window.trimmingCharacters(in: .whitespacesAndNewlines)
        let wLower = wTrim.lowercased()
        let isContainer = isContainerApp(bundleID: bundleID, appName: appName)

        // 1. Empty or bare app-name / generic window title -> black-box (never an app-wide rule for container apps)
        if wTrim.isEmpty || (isContainer && (wLower == aLower || genericWindowTitles.contains(wLower))) {
            return ExtractedSubject(
                key: "blackbox:\(bLower)",
                displayName: appName.isEmpty ? "Unknown App" : appName,
                suggestedPattern: "",
                suggestedMatchType: .bundleEquals,
                suggestedBundleFilter: nil,
                isBlackBox: true
            )
        }

        // 2. Browsers: always stay inside browser extraction (NEVER fall through to IDE " / " split or Safari/Chrome bundle rule)
        if browserBundles.contains(bLower) {
            if let host = extractHost(from: wTrim) {
                return ExtractedSubject(
                    key: "host:\(host.lowercased())",
                    displayName: host,
                    suggestedPattern: host,
                    suggestedMatchType: .windowContains,
                    suggestedBundleFilter: nil,
                    isBlackBox: false
                )
            }
            if wLower.hasSuffix(" / x") || wLower.contains(" on x:") || wLower.contains(" on x ") {
                return ExtractedSubject(
                    key: "host:x.com",
                    displayName: "X (Twitter)",
                    suggestedPattern: "/ X",
                    suggestedMatchType: .windowContains,
                    suggestedBundleFilter: bundleID,
                    isBlackBox: false
                )
            }
            if wLower.contains(" - youtube") {
                return ExtractedSubject(
                    key: "host:youtube.com",
                    displayName: "youtube.com",
                    suggestedPattern: "YouTube",
                    suggestedMatchType: .windowContains,
                    suggestedBundleFilter: bundleID,
                    isBlackBox: false
                )
            }
            return ExtractedSubject(
                key: "blackbox:\(bLower)",
                displayName: appName.isEmpty ? "Browser" : appName,
                suggestedPattern: "",
                suggestedMatchType: .bundleEquals,
                suggestedBundleFilter: nil,
                isBlackBox: true
            )
        }

        // 3. T3 Code / IDE slash format: "<Project> / <Topic>"
        if wTrim.contains(" / ") {
            let parts = wTrim.components(separatedBy: " / ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let first = parts.first ?? ""
            let second = parts.dropFirst().first ?? ""
            if !first.isEmpty && first.lowercased() != "no project" {
                return ExtractedSubject(
                    key: "proj:\(bLower)|\(first.lowercased())",
                    displayName: first,
                    suggestedPattern: first,
                    suggestedMatchType: .windowContains,
                    suggestedBundleFilter: nil,
                    isBlackBox: false
                )
            } else if !second.isEmpty {
                let short = String(second.prefix(40))
                return ExtractedSubject(
                    key: "topic:\(bLower)|\(short.lowercased())",
                    displayName: short,
                    suggestedPattern: short,
                    suggestedMatchType: .windowContains,
                    suggestedBundleFilter: bundleID,
                    isBlackBox: false
                )
            }
        }

        // 4. Slack workspace format: "<Channel> - <Workspace> - Slack"
        if bLower.contains("slack") {
            let parts = wTrim.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            if parts.count >= 3, parts.last?.lowercased() == "slack" {
                let workspace = parts[parts.count - 2]
                if !workspace.isEmpty {
                    return ExtractedSubject(
                        key: "slack:\(workspace.lowercased())",
                        displayName: "\(workspace) · Slack",
                        suggestedPattern: "- \(workspace) - Slack",
                        suggestedMatchType: .windowContains,
                        suggestedBundleFilter: bundleID,
                        isBlackBox: false
                    )
                }
            }
        }

        // 5. Multi-purpose container apps without a clear project/domain title stay black-box
        //    so Clarify never asks to bind the entire app (e.g. T3 Code, Terminal, ChatGPT) to one tag.
        if isContainer {
            return ExtractedSubject(
                key: "blackbox:\(bLower)",
                displayName: appName.isEmpty ? String(wTrim.prefix(40)) : appName,
                suggestedPattern: "",
                suggestedMatchType: .bundleEquals,
                suggestedBundleFilter: nil,
                isBlackBox: true
            )
        }

        // 6. Single-purpose standalone app (Mail, Figma, BitTorrent Neo, Vupilo, GitPico, etc.)
        let cleanTitle = String(wTrim.prefix(48))
        let display = appName.isEmpty ? cleanTitle : appName
        return ExtractedSubject(
            key: "app:\(bLower)",
            displayName: display,
            suggestedPattern: bundleID.isEmpty ? appName : bundleID,
            suggestedMatchType: bundleID.isEmpty ? .appContains : .bundleEquals,
            suggestedBundleFilter: nil,
            isBlackBox: false
        )
    }

    private static let hostRegex = try! NSRegularExpression(
        pattern: #"(?:https?://)?([a-zA-Z0-9-]+(?:\.[a-zA-Z0-9-]+)+)(?:/|\b)"#
    )

    static func extractHost(from text: String) -> String? {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = hostRegex.matches(in: text, range: range)
        for match in matches.reversed() {
            guard match.numberOfRanges > 1,
                  let r = Range(match.range(at: 1), in: text) else { continue }
            var host = String(text[r]).lowercased()
            if host.hasPrefix("www.") { host = String(host.dropFirst(4)) }
            // Filter out common file extensions mistaken for domains (e.g. "report.md", "app.swift")
            let tld = host.split(separator: ".").last.map(String.init) ?? ""
            let ignoredTlds: Set<String> = ["swift", "ts", "tsx", "js", "py", "md", "json", "txt", "png", "jpg", "pdf", "app", "dmg", "zip", "log", "sqlite", "yml", "yaml"]
            if !ignoredTlds.contains(tld) && host.contains(".") {
                return host
            }
        }
        return nil
    }
}

// MARK: - Exact Time Breakdown Engine (0-Token, Unbounded SQLite Accuracy)

struct TimeBreakdown: Equatable, Sendable {
    let totalSeconds: TimeInterval
    let classifiedSeconds: TimeInterval
    let unclassifiedSeconds: TimeInterval
    let blackBoxSeconds: TimeInterval
    let tagSlices: [ReportContent.TagSlice]
    let projectSlices: [ReportContent.ProjectSlice]

    static let empty = TimeBreakdown(
        totalSeconds: 0,
        classifiedSeconds: 0,
        unclassifiedSeconds: 0,
        blackBoxSeconds: 0,
        tagSlices: [],
        projectSlices: []
    )

    var classifiedPercentage: Int {
        guard totalSeconds > 0 else { return 0 }
        return Int((classifiedSeconds / totalSeconds * 100).rounded())
    }
}

// MARK: - Compiled Lock-Free Batch Matcher & Single-Pass Analytics Engine

/// Pre-compiles rules, regexes, overrides, and legacy keywords once per analytics pass and
/// memoizes subject extraction & rule classification by unique `(bundleID, appName, window, contextHint)`.
/// Eliminates Foundation's global `LocaleCache` lock contention and avoids classifying identical
/// window titles thousands of times over.
final class TimeAuditMatcher {
    private struct CompiledRule {
        let matchType: ClassificationRule.MatchType
        let tag: ActivityTag?
        let score: Int
        let order: Int
        let patternLower: String
        let patternUTF8: [UInt8]
        let bundleFilterLower: String?
        let bundleFilterUTF8: [UInt8]?
        let regex: NSRegularExpression?
    }

    private struct CompiledOverride {
        let start: Date
        let end: Date
        let bundleIDLower: String
        let tag: ActivityTag?
    }

    private struct CompiledKeyword {
        let utf8: [UInt8]
        let length: Int
    }

    private struct SubjectKey: Hashable {
        let bundleID: String
        let appName: String
        let window: String
    }

    private struct RuleKey: Hashable {
        let bundleID: String
        let appName: String
        let window: String
        let contextHint: String?
    }

    private let compiledRules: [CompiledRule]
    private let compiledOverrides: [CompiledOverride]
    private let overrideMinStart: Date
    private let overrideMaxEnd: Date
    private let hasOverrides: Bool

    private let workKeywords: [CompiledKeyword]
    private let personalKeywords: [CompiledKeyword]
    private let hasLegacyRules: Bool
    private let legacyWorkTag: ActivityTag?
    private let legacyPersonalTag: ActivityTag?

    private var subjectCache: [SubjectKey: ExtractedSubject] = [:]
    private var ruleCache: [RuleKey: ActivityTag?] = [:]

    init(config: TimeAuditConfig, legacyRules: ProjectCategoryRules = .empty) {
        let tagsByID = Dictionary(config.tags.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

        // Pre-sort rules by score descending (tie-broken by original order) so the first match wins.
        var rules: [CompiledRule] = []
        rules.reserveCapacity(config.rules.count)
        for (idx, rule) in config.rules.enumerated() {
            let pat = rule.pattern.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !pat.isEmpty else { continue }
            let patLower = pat.lowercased()
            let filterTrimmed = rule.bundleFilter?.trimmingCharacters(in: .whitespacesAndNewlines)
            let filterLower = (filterTrimmed?.isEmpty == false) ? filterTrimmed!.lowercased() : nil
            let regex: NSRegularExpression? = rule.matchType == .windowRegex
                ? (try? NSRegularExpression(pattern: pat, options: [.caseInsensitive]))
                : nil
            let score = rule.priority * 1000 + min(pat.count, 500)
            rules.append(CompiledRule(
                matchType: rule.matchType,
                tag: tagsByID[rule.tagID],
                score: score,
                order: idx,
                patternLower: patLower,
                patternUTF8: Array(patLower.utf8),
                bundleFilterLower: filterLower,
                bundleFilterUTF8: filterLower.map { Array($0.utf8) },
                regex: regex
            ))
        }
        rules.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            return lhs.order < rhs.order
        }
        self.compiledRules = rules

        let sortedOverrides = config.overrides
            .sorted { $0.updatedAt > $1.updatedAt }
            .map { ov in
                CompiledOverride(
                    start: ov.start,
                    end: ov.end,
                    bundleIDLower: ov.bundleID.lowercased(),
                    tag: tagsByID[ov.tagID]
                )
            }
        self.compiledOverrides = sortedOverrides
        self.hasOverrides = !sortedOverrides.isEmpty
        self.overrideMinStart = sortedOverrides.map(\.start).min() ?? .distantFuture
        self.overrideMaxEnd = sortedOverrides.map(\.end).max() ?? .distantPast

        func compileKeywords(_ raw: [String]) -> [CompiledKeyword] {
            raw.compactMap { item -> CompiledKeyword? in
                let clean = item.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                guard !clean.isEmpty else { return nil }
                return CompiledKeyword(utf8: Array(clean.utf8), length: clean.count)
            }
            .sorted { $0.length > $1.length }
        }
        self.workKeywords = compileKeywords(legacyRules.workKeywords)
        self.personalKeywords = compileKeywords(legacyRules.personalKeywords)
        self.hasLegacyRules = !self.workKeywords.isEmpty || !self.personalKeywords.isEmpty
        self.legacyWorkTag = config.tags.first { $0.category == .work }
        self.legacyPersonalTag = config.tags.first { $0.id == "side-product" } ?? config.tags.first { $0.category == .personal }
    }

    func subject(for sample: ActivitySample) -> ExtractedSubject {
        let key = SubjectKey(bundleID: sample.bundleID, appName: sample.appName, window: sample.window)
        if let cached = subjectCache[key] {
            return cached
        }
        let extracted = ActivitySubjectExtractor.extract(
            bundleID: sample.bundleID,
            appName: sample.appName,
            window: sample.window
        )
        subjectCache[key] = extracted
        return extracted
    }

    func classify(sample: ActivitySample, subject: ExtractedSubject? = nil) -> ActivityTag? {
        // 1. Explicit time-block overrides (fast range guard skips O(overrides) when empty or non-overlapping)
        if hasOverrides && sample.start < overrideMaxEnd && sample.end > overrideMinStart {
            let bundleLower = sample.bundleID.lowercased()
            for ov in compiledOverrides {
                guard ov.start < sample.end && ov.end > sample.start else { continue }
                if !ov.bundleIDLower.isEmpty && bundleLower != ov.bundleIDLower { continue }
                // First match in updatedAt-descending order matches original TimeAuditConfig.classify semantics.
                if let tag = ov.tag { return tag }
                break
            }
        }

        // 2. Memoized deterministic rules + legacy fallback
        let key = RuleKey(
            bundleID: sample.bundleID,
            appName: sample.appName,
            window: sample.window,
            contextHint: sample.contextHint
        )
        if let cached = ruleCache[key] {
            return cached
        }

        let resolved = classifyByRulesAndLegacy(sample: sample, preExtractedSubject: subject)
        ruleCache[key] = resolved
        return resolved
    }

    private func classifyByRulesAndLegacy(sample: ActivitySample, preExtractedSubject: ExtractedSubject?) -> ActivityTag? {
        var bundleLower = sample.bundleID.lowercased()
        var appLower = sample.appName.lowercased()
        var windowLower = sample.window.lowercased()
        var contextLower = sample.contextHint?.lowercased() ?? ""
        var cachedSubjectLower: String?

        if !compiledRules.isEmpty {
            let matchedTag: ActivityTag?? = bundleLower.withUTF8 { bundleBuf in
                appLower.withUTF8 { appBuf in
                    windowLower.withUTF8 { windowBuf in
                        contextLower.withUTF8 { contextBuf in
                            for rule in compiledRules {
                                if let filterUTF8 = rule.bundleFilterUTF8 {
                                    guard FastStringMatch.utf8Contains(bundleBuf, needle: filterUTF8) else { continue }
                                }
                                let matched: Bool
                                switch rule.matchType {
                                case .windowContains:
                                    matched = (!windowBuf.isEmpty && FastStringMatch.utf8Contains(windowBuf, needle: rule.patternUTF8))
                                        || (rule.bundleFilterLower == nil && !appBuf.isEmpty && FastStringMatch.utf8Contains(appBuf, needle: rule.patternUTF8))
                                        || (!contextBuf.isEmpty && FastStringMatch.utf8Contains(contextBuf, needle: rule.patternUTF8))
                                case .bundleEquals:
                                    matched = FastStringMatch.utf8Equals(bundleBuf, needle: rule.patternUTF8)
                                case .appContains:
                                    matched = !appBuf.isEmpty && FastStringMatch.utf8Contains(appBuf, needle: rule.patternUTF8)
                                case .windowRegex:
                                    let haystack = sample.window.isEmpty ? (sample.contextHint ?? "") : sample.window
                                    if haystack.isEmpty {
                                        matched = false
                                    } else if let regex = rule.regex {
                                        let range = NSRange(haystack.startIndex..<haystack.endIndex, in: haystack)
                                        matched = regex.firstMatch(in: haystack, range: range) != nil
                                    } else {
                                        matched = false
                                    }
                                case .projectContains:
                                    let subjLower: String
                                    if let existing = cachedSubjectLower {
                                        subjLower = existing
                                    } else {
                                        let s = preExtractedSubject ?? self.subject(for: sample)
                                        subjLower = s.displayName.lowercased()
                                        cachedSubjectLower = subjLower
                                    }
                                    matched = FastStringMatch.utf8Contains(lowercasedHaystack: subjLower, lowercasedNeedleUTF8: rule.patternUTF8)
                                        || (!windowBuf.isEmpty && FastStringMatch.utf8Contains(windowBuf, needle: rule.patternUTF8))
                                        || (!appBuf.isEmpty && FastStringMatch.utf8Contains(appBuf, needle: rule.patternUTF8))
                                        || (!contextBuf.isEmpty && FastStringMatch.utf8Contains(contextBuf, needle: rule.patternUTF8))
                                }
                                if matched {
                                    // Rules are sorted by score desc, original order asc; first match is always best.
                                    return .some(rule.tag)
                                }
                            }
                            return nil
                        }
                    }
                }
            }
            if let hit = matchedTag, let tag = hit {
                return tag
            }
        }

        // 3. Fallback to pre-compiled legacy Work / Personal keyword lists
        if hasLegacyRules {
            let cat = classifyLegacy(windowLower: &windowLower, appLower: &appLower)
            if cat == .work { return legacyWorkTag }
            if cat == .personal { return legacyPersonalTag }
        }
        return nil
    }

    private func classifyLegacy(windowLower: inout String, appLower: inout String) -> ReportContent.Category {
        @inline(__always)
        func longestMatch(in keywords: [CompiledKeyword], text: UnsafeBufferPointer<UInt8>) -> Int {
            guard !text.isEmpty else { return 0 }
            // Keywords are pre-sorted by length descending, so the first hit is the longest match.
            for kw in keywords {
                if FastStringMatch.utf8Contains(text, needle: kw.utf8) {
                    return kw.length
                }
            }
            return 0
        }

        let projectResult: ReportContent.Category? = windowLower.withUTF8 { buf in
            let work = longestMatch(in: workKeywords, text: buf)
            let personal = longestMatch(in: personalKeywords, text: buf)
            if work > personal { return .work }
            if personal > work { return .personal }
            if work > 0 && personal > 0 { return .other }
            return nil
        }
        if let projectResult { return projectResult }

        return appLower.withUTF8 { buf in
            let work = longestMatch(in: workKeywords, text: buf)
            let personal = longestMatch(in: personalKeywords, text: buf)
            if work > personal { return .work }
            if personal > work { return .personal }
            return .other
        }
    }
}

private struct BreakdownAccumulator {
    let interval: DateInterval
    var totalSeconds: TimeInterval = 0
    var classifiedSeconds: TimeInterval = 0
    var unclassifiedSeconds: TimeInterval = 0
    var blackBoxSeconds: TimeInterval = 0
    var byTag: [String: (tag: ActivityTag, seconds: TimeInterval)] = [:]

    struct ProjectAcc {
        let key: String
        var displayName: String
        var appName: String
        var bundleID: String
        var tagID: String?
        var tagName: String?
        var seconds: TimeInterval
        var isBlackBox: Bool
    }
    var byProject: [String: ProjectAcc] = [:]

    mutating func add(sample: ActivitySample, subject: ExtractedSubject, matchedTag: ActivityTag?) {
        let dur = sample.clampedDuration(in: interval)
        guard dur > 0 else { return }
        totalSeconds += dur

        if let tag = matchedTag {
            classifiedSeconds += dur
            var entry = byTag[tag.id] ?? (tag, 0)
            entry.seconds += dur
            byTag[tag.id] = entry
        } else {
            unclassifiedSeconds += dur
            if subject.isBlackBox {
                blackBoxSeconds += dur
            }
        }

        let projKey = "\(subject.key)|\(matchedTag?.id ?? "")"
        if var existing = byProject[projKey] {
            existing.seconds += dur
            byProject[projKey] = existing
        } else {
            byProject[projKey] = ProjectAcc(
                key: subject.key,
                displayName: subject.displayName,
                appName: sample.appName,
                bundleID: sample.bundleID,
                tagID: matchedTag?.id,
                tagName: matchedTag?.name,
                seconds: dur,
                isBlackBox: subject.isBlackBox
            )
        }
    }

    func build() -> TimeBreakdown {
        guard totalSeconds > 0 else { return .empty }
        var tagSlices = byTag.values
            .filter { $0.seconds >= 15 }
            .sorted {
                if $0.seconds != $1.seconds { return $0.seconds > $1.seconds }
                return $0.tag.id < $1.tag.id
            }
            .map {
                ReportContent.TagSlice(
                    tagID: $0.tag.id,
                    tagName: $0.tag.name,
                    colorName: $0.tag.colorName,
                    seconds: $0.seconds
                )
            }

        if unclassifiedSeconds >= 15 {
            tagSlices.append(ReportContent.TagSlice(
                tagID: "unclassified",
                tagName: "Unclassified",
                colorName: "gray",
                seconds: unclassifiedSeconds
            ))
        }

        let projectSlices = byProject.values
            .filter { $0.seconds >= 60 }
            .sorted {
                if $0.seconds != $1.seconds { return $0.seconds > $1.seconds }
                return $0.key < $1.key
            }
            .prefix(20)
            .map {
                ReportContent.ProjectSlice(
                    projectKey: $0.key,
                    displayName: $0.displayName,
                    appName: $0.appName,
                    bundleID: $0.bundleID,
                    tagID: $0.tagID,
                    tagName: $0.tagName,
                    seconds: $0.seconds,
                    isBlackBox: $0.isBlackBox
                )
            }

        return TimeBreakdown(
            totalSeconds: totalSeconds,
            classifiedSeconds: classifiedSeconds,
            unclassifiedSeconds: unclassifiedSeconds,
            blackBoxSeconds: blackBoxSeconds,
            tagSlices: tagSlices,
            projectSlices: Array(projectSlices)
        )
    }
}

private struct ClarificationAccumulator {
    let interval: DateInterval
    let blackBoxCutoff: Date

    struct SubjectBucket {
        let subject: ExtractedSubject
        var seconds: TimeInterval = 0
        var count: Int = 0
        var bundleID: String
        var appName: String
        var sampleWindow: String
        var lastSeen: Date
    }

    var unclassifiedBuckets: [String: SubjectBucket] = [:]
    var blackBoxSamples: [ActivitySample] = []

    init(interval: DateInterval, blackBoxLookback: TimeInterval) {
        self.interval = interval
        self.blackBoxCutoff = interval.end.addingTimeInterval(-blackBoxLookback)
    }

    mutating func addUnclassified(sample: ActivitySample, subject: ExtractedSubject, duration: TimeInterval) {
        if subject.isBlackBox {
            if sample.end >= blackBoxCutoff {
                blackBoxSamples.append(sample)
            }
            return
        }
        if var bucket = unclassifiedBuckets[subject.key] {
            bucket.seconds += duration
            bucket.count += 1
            if sample.end > bucket.lastSeen {
                bucket.lastSeen = sample.end
                if !sample.window.isEmpty { bucket.sampleWindow = sample.window }
            }
            unclassifiedBuckets[subject.key] = bucket
        } else {
            unclassifiedBuckets[subject.key] = SubjectBucket(
                subject: subject,
                seconds: duration,
                count: 1,
                bundleID: sample.bundleID,
                appName: sample.appName,
                sampleWindow: sample.window,
                lastSeen: sample.end
            )
        }
    }

    func build(
        config: TimeAuditConfig,
        minProjectSeconds: TimeInterval,
        minBlackBoxSeconds: TimeInterval,
        maxItems: Int
    ) -> [ClarificationItem] {
        var items: [ClarificationItem] = []

        for bucket in unclassifiedBuckets.values where bucket.seconds >= minProjectSeconds {
            let key = "rule:\(bucket.subject.key)"
            if config.dismissedKeys[key] != nil { continue }
            let durText = Self.compactDuration(bucket.seconds)
            items.append(ClarificationItem(
                id: key,
                kind: .unclassifiedProject,
                title: bucket.subject.displayName,
                subtitle: "\(bucket.appName) · \(durText) across \(bucket.count) sessions",
                question: "How should \"\(bucket.subject.displayName)\" be tagged? Confirm once to auto-classify future & past sessions.",
                totalSeconds: bucket.seconds,
                sessionCount: bucket.count,
                sampleWindow: bucket.sampleWindow,
                bundleID: bucket.bundleID,
                appName: bucket.appName,
                suggestedPattern: bucket.subject.suggestedPattern,
                suggestedMatchType: bucket.subject.suggestedMatchType,
                suggestedBundleFilter: bucket.subject.suggestedBundleFilter,
                suggestedTagID: nil,
                blockStart: nil,
                blockEnd: nil
            ))
        }

        let sortedBB = blackBoxSamples.sorted { $0.start < $1.start }
        struct BBCluster {
            var bundleID: String
            var appName: String
            var start: Date
            var end: Date
            var activeSeconds: TimeInterval
            var count: Int
        }
        var clusters: [BBCluster] = []
        for s in sortedBB {
            let dur = s.clampedDuration(in: interval)
            if var last = clusters.last,
               last.bundleID.caseInsensitiveCompare(s.bundleID) == .orderedSame,
               s.start.timeIntervalSince(last.end) <= 300 {
                last.end = max(last.end, s.end)
                last.activeSeconds += dur
                last.count += 1
                clusters[clusters.count - 1] = last
            } else {
                clusters.append(BBCluster(
                    bundleID: s.bundleID,
                    appName: s.appName,
                    start: s.start,
                    end: s.end,
                    activeSeconds: dur,
                    count: 1
                ))
            }
        }

        for cluster in clusters where cluster.activeSeconds >= minBlackBoxSeconds {
            let hourBucket = Int(cluster.start.timeIntervalSince1970 / 1800)
            let key = "bb:\(cluster.bundleID.lowercased()):\(hourBucket)"
            if config.dismissedKeys[key] != nil { continue }
            let span = "\(cluster.start.formatted(date: .abbreviated, time: .shortened))–\(cluster.end.formatted(date: .omitted, time: .shortened))"
            let durText = Self.compactDuration(cluster.activeSeconds)
            items.append(ClarificationItem(
                id: key,
                kind: .blackBoxSession,
                title: "\(cluster.appName) · \(durText)",
                subtitle: span,
                question: "\(cluster.appName) doesn't expose conversation titles. Tag this \(durText) block or skip it?",
                totalSeconds: cluster.activeSeconds,
                sessionCount: cluster.count,
                sampleWindow: cluster.appName,
                bundleID: cluster.bundleID,
                appName: cluster.appName,
                suggestedPattern: "",
                suggestedMatchType: .bundleEquals,
                suggestedBundleFilter: nil,
                suggestedTagID: nil,
                blockStart: cluster.start,
                blockEnd: cluster.end
            ))
        }

        return items
            .sorted {
                if $0.totalSeconds != $1.totalSeconds { return $0.totalSeconds > $1.totalSeconds }
                return $0.id < $1.id
            }
            .prefix(maxItems)
            .map { $0 }
    }

    private static func compactDuration(_ seconds: TimeInterval) -> String {
        let mins = Int((seconds / 60).rounded())
        if mins >= 60 {
            let h = mins / 60
            let m = mins % 60
            return m > 0 ? "\(h)h \(m)m" : "\(h)h"
        }
        return "\(max(1, mins))m"
    }
}

struct TimeAuditSnapshot: Equatable, Sendable {
    let selectedDay: TimeBreakdown
    let recent7d: TimeBreakdown
    let recent14d: TimeBreakdown
    let clarifications: [ClarificationItem]
}

enum TimeAuditAnalyzer {
    /// Computes selected-day, 7-day, 14-day breakdowns and pending clarifications in a SINGLE pass
    /// with a shared compiled matcher and cooperative cancellation checkpoints.
    static func analyze(
        samples14d: [ActivitySample],
        externalDaySamples: [ActivitySample]?,
        dayInterval: DateInterval,
        interval7d: DateInterval,
        interval14d: DateInterval,
        config: TimeAuditConfig,
        legacyRules: ProjectCategoryRules = .empty
    ) -> TimeAuditSnapshot? {
        let matcher = TimeAuditMatcher(config: config, legacyRules: legacyRules)
        let dayInside14d = externalDaySamples == nil
        var accDay = BreakdownAccumulator(interval: dayInterval)
        var acc7d = BreakdownAccumulator(interval: interval7d)
        var acc14d = BreakdownAccumulator(interval: interval14d)
        var accClar = ClarificationAccumulator(interval: interval14d, blackBoxLookback: 7 * 86_400)

        for (idx, sample) in samples14d.enumerated() {
            if idx & 0xFF == 0 && Task.isCancelled { return nil }
            let dur14 = sample.clampedDuration(in: interval14d)
            guard dur14 > 0 else { continue }

            let subject = matcher.subject(for: sample)
            let matchedTag = matcher.classify(sample: sample, subject: subject)

            acc14d.add(sample: sample, subject: subject, matchedTag: matchedTag)
            if sample.start < interval7d.end && sample.end > interval7d.start {
                acc7d.add(sample: sample, subject: subject, matchedTag: matchedTag)
            }
            if dayInside14d && sample.start < dayInterval.end && sample.end > dayInterval.start {
                accDay.add(sample: sample, subject: subject, matchedTag: matchedTag)
            }
            if matchedTag == nil {
                accClar.addUnclassified(sample: sample, subject: subject, duration: dur14)
            }
        }

        if let externalDaySamples {
            for (idx, sample) in externalDaySamples.enumerated() {
                if idx & 0xFF == 0 && Task.isCancelled { return nil }
                guard sample.clampedDuration(in: dayInterval) > 0 else { continue }
                let subject = matcher.subject(for: sample)
                let matchedTag = matcher.classify(sample: sample, subject: subject)
                accDay.add(sample: sample, subject: subject, matchedTag: matchedTag)
            }
        }

        if Task.isCancelled { return nil }
        return TimeAuditSnapshot(
            selectedDay: accDay.build(),
            recent7d: acc7d.build(),
            recent14d: acc14d.build(),
            clarifications: accClar.build(
                config: config,
                minProjectSeconds: 15 * 60,
                minBlackBoxSeconds: 20 * 60,
                maxItems: 12
            )
        )
    }
}

enum TimeBreakdownEngine {
    static func compute(
        samples: [ActivitySample],
        in interval: DateInterval,
        config: TimeAuditConfig,
        legacyRules: ProjectCategoryRules = .empty
    ) -> TimeBreakdown {
        guard !samples.isEmpty else { return .empty }
        let matcher = TimeAuditMatcher(config: config, legacyRules: legacyRules)
        var acc = BreakdownAccumulator(interval: interval)
        for sample in samples {
            guard sample.clampedDuration(in: interval) > 0 else { continue }
            let subject = matcher.subject(for: sample)
            let matchedTag = matcher.classify(sample: sample, subject: subject)
            acc.add(sample: sample, subject: subject, matchedTag: matchedTag)
        }
        return acc.build()
    }
}

// MARK: - Proactive Clarification Inbox Models

struct ClarificationItem: Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case unclassifiedProject
        case blackBoxSession
        case aiQuestion
    }

    let id: String
    let kind: Kind
    let title: String
    let subtitle: String
    let question: String
    let totalSeconds: TimeInterval
    let sessionCount: Int
    let sampleWindow: String
    let bundleID: String
    let appName: String
    let suggestedPattern: String
    let suggestedMatchType: ClassificationRule.MatchType
    let suggestedBundleFilter: String?
    let suggestedTagID: String?
    let blockStart: Date?
    let blockEnd: Date?
}

enum ClarificationDetector {
    /// Scans recent activity samples (0-token, sub-10ms) and surfaces the highest-impact
    /// unclassified projects (>= 15 min) and long black-box sessions (>= 20 min).
    static func detect(
        samples: [ActivitySample],
        in interval: DateInterval,
        config: TimeAuditConfig,
        legacyRules: ProjectCategoryRules = .empty,
        minProjectSeconds: TimeInterval = 15 * 60,
        minBlackBoxSeconds: TimeInterval = 20 * 60,
        blackBoxLookback: TimeInterval = 7 * 86_400,
        maxItems: Int = 12
    ) -> [ClarificationItem] {
        guard !samples.isEmpty else { return [] }
        let matcher = TimeAuditMatcher(config: config, legacyRules: legacyRules)
        var acc = ClarificationAccumulator(interval: interval, blackBoxLookback: blackBoxLookback)
        for sample in samples {
            let dur = sample.clampedDuration(in: interval)
            guard dur > 0 else { continue }
            let subject = matcher.subject(for: sample)
            if matcher.classify(sample: sample, subject: subject) != nil { continue }
            acc.addUnclassified(sample: sample, subject: subject, duration: dur)
        }
        return acc.build(
            config: config,
            minProjectSeconds: minProjectSeconds,
            minBlackBoxSeconds: minBlackBoxSeconds,
            maxItems: maxItems
        )
    }
}

// MARK: - Assistant Chat & Action Models

struct AssistantAction: Codable, Equatable, Identifiable, Sendable {
    enum ActionType: String, Codable, Sendable {
        case addRule
        case removeRule
        case addTag
        case renameTag
        case addMemory
        case addTimeOverride
    }

    let id: String
    let type: ActionType
    let tagID: String?
    let tagName: String?
    let colorName: String?
    let category: String?
    let matchType: String?
    let pattern: String?
    let bundleFilter: String?
    let note: String?
    let text: String?
    let startISO: String?
    let endISO: String?
    let bundleID: String?

    init(id: String = UUID().uuidString.lowercased(),
         type: ActionType,
         tagID: String? = nil,
         tagName: String? = nil,
         colorName: String? = nil,
         category: String? = nil,
         matchType: String? = nil,
         pattern: String? = nil,
         bundleFilter: String? = nil,
         note: String? = nil,
         text: String? = nil,
         startISO: String? = nil,
         endISO: String? = nil,
         bundleID: String? = nil) {
        self.id = id
        self.type = type
        self.tagID = tagID
        self.tagName = tagName
        self.colorName = colorName
        self.category = category
        self.matchType = matchType
        self.pattern = pattern
        self.bundleFilter = bundleFilter
        self.note = note
        self.text = text
        self.startISO = startISO
        self.endISO = endISO
        self.bundleID = bundleID
    }

    private enum CodingKeys: String, CodingKey {
        case id, type, tagID, tagName, colorName, category, matchType, pattern, bundleFilter, note, text, startISO, endISO, bundleID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString.lowercased()
        type = try c.decode(ActionType.self, forKey: .type)
        tagID = try c.decodeIfPresent(String.self, forKey: .tagID)
        tagName = try c.decodeIfPresent(String.self, forKey: .tagName)
        colorName = try c.decodeIfPresent(String.self, forKey: .colorName)
        category = try c.decodeIfPresent(String.self, forKey: .category)
        matchType = try c.decodeIfPresent(String.self, forKey: .matchType)
        pattern = try c.decodeIfPresent(String.self, forKey: .pattern)
        bundleFilter = try c.decodeIfPresent(String.self, forKey: .bundleFilter)
        note = try c.decodeIfPresent(String.self, forKey: .note)
        text = try c.decodeIfPresent(String.self, forKey: .text)
        startISO = try c.decodeIfPresent(String.self, forKey: .startISO)
        endISO = try c.decodeIfPresent(String.self, forKey: .endISO)
        bundleID = try c.decodeIfPresent(String.self, forKey: .bundleID)
    }
}

struct AssistantFollowUp: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let question: String
    let suggestedPattern: String?
    let suggestedTagID: String?

    init(id: String = UUID().uuidString.lowercased(),
         question: String,
         suggestedPattern: String? = nil,
         suggestedTagID: String? = nil) {
        self.id = id
        self.question = question
        self.suggestedPattern = suggestedPattern
        self.suggestedTagID = suggestedTagID
    }

    private enum CodingKeys: String, CodingKey { case id, question, suggestedPattern, suggestedTagID }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString.lowercased()
        question = try c.decode(String.self, forKey: .question)
        suggestedPattern = try c.decodeIfPresent(String.self, forKey: .suggestedPattern)
        suggestedTagID = try c.decodeIfPresent(String.self, forKey: .suggestedTagID)
    }
}

struct AssistantReply: Codable, Equatable, Sendable {
    let reply: String
    let actions: [AssistantAction]
    let followUpQuestions: [AssistantFollowUp]

    init(reply: String, actions: [AssistantAction] = [], followUpQuestions: [AssistantFollowUp] = []) {
        self.reply = reply
        self.actions = actions
        self.followUpQuestions = followUpQuestions
    }

    private enum CodingKeys: String, CodingKey { case reply, actions, followUpQuestions }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        reply = try c.decode(String.self, forKey: .reply)
        actions = try c.decodeIfPresent([AssistantAction].self, forKey: .actions) ?? []
        followUpQuestions = try c.decodeIfPresent([AssistantFollowUp].self, forKey: .followUpQuestions) ?? []
    }
}

struct AssistantChatMessage: Codable, Equatable, Identifiable, Sendable {
    enum Role: String, Codable, Sendable { case user, assistant }

    let id: String
    let role: Role
    let text: String
    let createdAt: Date
    let appliedSummaries: [String]
    let followUps: [AssistantFollowUp]

    init(id: String = UUID().uuidString.lowercased(),
         role: Role,
         text: String,
         createdAt: Date = Date(),
         appliedSummaries: [String] = [],
         followUps: [AssistantFollowUp] = []) {
        self.id = id
        self.role = role
        self.text = text
        self.createdAt = createdAt
        self.appliedSummaries = appliedSummaries
        self.followUps = followUps
    }
}
