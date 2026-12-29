import Foundation

enum ReportKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case hour, day, week

    /// Active report cadences scheduled and displayed in the UI.
    /// `.hour` is retained in the enum solely to decode legacy SQLite rows cleanly.
    static let activeCases: [ReportKind] = [.day, .week]

    var id: String { rawValue }
    var title: String {
        switch self {
        case .hour: "Hourly"
        case .day: "Daily"
        case .week: "Weekly"
        }
    }

    var component: Calendar.Component {
        switch self {
        case .hour: .hour
        case .day: .day
        case .week: .weekOfYear
        }
    }

    var dependency: ReportKind? {
        switch self {
        case .hour, .day: nil
        case .week: .day
        }
    }
}

struct ReportPeriod: Identifiable, Equatable {
    let kind: ReportKind
    let start: Date
    let end: Date
    var isManual = false
    var id: String {
        let prefix = isManual ? "manual:" : ""
        return "\(prefix)\(kind.rawValue):\(Int(start.timeIntervalSince1970)):\(Int(end.timeIntervalSince1970))"
    }
    var label: String {
        if isManual {
            return "\(start.formatted(date: .abbreviated, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))"
        }
        if kind == .hour { return start.formatted(date: .abbreviated, time: .shortened) }
        if kind == .day { return start.formatted(date: .abbreviated, time: .omitted) }
        return "\(start.formatted(date: .abbreviated, time: .omitted)) – \(end.addingTimeInterval(-1).formatted(date: .abbreviated, time: .omitted))"
    }
}

enum ReportCalendar {
    static func local() -> Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = .current
        return calendar
    }

    static func closedPeriods(kind: ReportKind, first: Date, now: Date, calendar: Calendar) -> [ReportPeriod] {
        guard first <= now else { return [] }
        var result: [ReportPeriod] = []
        var cursor = first
        while let interval = calendar.dateInterval(of: kind.component, for: cursor),
              interval.end <= now, interval.end > cursor {
            result.append(.init(kind: kind, start: interval.start, end: interval.end))
            cursor = interval.end
        }
        return result
    }
}

enum ReportState: String { case pending, ready, failed }

struct StoredReport: Identifiable {
    let period: ReportPeriod
    let state: ReportState
    let content: ReportContent?
    let nextAttempt: Date
    var id: String { period.id }
}

struct ProjectCategoryRules: Equatable, Sendable {
    var workKeywords: [String]
    var personalKeywords: [String]

    static let empty = ProjectCategoryRules(workKeywords: [], personalKeywords: [])

    var isEmpty: Bool { workKeywords.isEmpty && personalKeywords.isEmpty }

    static func parse(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: ",，\n;；"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    static func format(_ keywords: [String]) -> String {
        keywords.joined(separator: ", ")
    }

    /// Classifies a report item against configured Work / Personal keywords.
    /// Matches against the project title first, then the update text; longer keyword matches win.
    func classify(project: String, update: String = "", fallback: ReportContent.Category = .other) -> ReportContent.Category {
        guard !isEmpty else { return fallback }
        let projectLower = project.lowercased()

        func bestMatchLength(in keywords: [String], text: String) -> Int {
            guard !text.isEmpty, !keywords.isEmpty else { return 0 }
            var copy = text
            return copy.withUTF8 { buf in
                var best = 0
                for raw in keywords {
                    let kw = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    guard kw.count > best else { continue }
                    if FastStringMatch.utf8Contains(buf, needle: Array(kw.utf8)) {
                        best = kw.count
                    }
                }
                return best
            }
        }

        let workProject = bestMatchLength(in: workKeywords, text: projectLower)
        let personalProject = bestMatchLength(in: personalKeywords, text: projectLower)
        if workProject > personalProject { return .work }
        if personalProject > workProject { return .personal }
        if workProject > 0 && personalProject > 0 { return fallback }

        let updateLower = update.lowercased()
        let workUpdate = bestMatchLength(in: workKeywords, text: updateLower)
        let personalUpdate = bestMatchLength(in: personalKeywords, text: updateLower)
        if workUpdate > personalUpdate { return .work }
        if personalUpdate > workUpdate { return .personal }
        return fallback
    }

    var promptGuidance: String? {
        guard !isEmpty else { return nil }
        var lines: [String] = []
        if !workKeywords.isEmpty {
            lines.append("- Work / company projects & keywords (`category=work`): \(workKeywords.joined(separator: ", "))")
        }
        if !personalKeywords.isEmpty {
            lines.append("- Personal / side projects & keywords (`category=personal`): \(personalKeywords.joined(separator: ", "))")
        }
        return lines.joined(separator: "\n")
    }
}

enum ReportCategoryFilter: String, CaseIterable, Identifiable, Sendable {
    case all, work, personal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "All"
        case .work: "Work"
        case .personal: "Personal"
        }
    }

    func matches(_ category: ReportContent.Category) -> Bool {
        switch self {
        case .all: true
        case .work: category == .work
        case .personal: category == .personal
        }
    }
}

struct ReportContent: Codable, Equatable, Sendable {
    enum Actor: String, Codable, CaseIterable, Sendable {
        case user, agent, teammate, system, unknown

        var title: String {
            switch self {
            case .user: "You"
            case .agent: "Agent"
            case .teammate: "Teammate"
            case .system: "System"
            case .unknown: "Unknown"
            }
        }
    }

    enum Responsibility: String, Codable, CaseIterable, Sendable {
        case personalDirect, personalDelegated, personalDecision, teamWork, observed, background, unknown

        var title: String {
            switch self {
            case .personalDirect: "Direct work"
            case .personalDelegated: "Delegated"
            case .personalDecision: "Decision"
            case .teamWork: "Team work"
            case .observed: "Observed"
            case .background: "Background"
            case .unknown: "Unclear"
            }
        }

        var isPersonalWork: Bool {
            self == .personalDirect || self == .personalDelegated || self == .personalDecision
        }
    }

    enum Category: String, Codable, CaseIterable, Sendable {
        case work, personal, other

        var title: String {
            switch self {
            case .work: "Work"
            case .personal: "Personal"
            case .other: "Other"
            }
        }
    }

    /// Legacy ownership enum retained solely to decode older SQLite report rows cleanly.
    private enum LegacyScope: String, Codable {
        case owned, directed, participated, observed, background, unknown
    }

    struct Item: Codable, Equatable, Sendable {
        let project: String
        let update: String
        let details: [String]?
        let timeHint: String?
        let status: Status
        let actor: Actor
        let responsibility: Responsibility
        let category: Category
        let tagID: String?
        let evidenceIDs: [String]

        init(project: String, update: String, status: Status, evidenceIDs: [String],
             actor: Actor = .unknown, responsibility: Responsibility = .unknown,
             category: Category = .other, tagID: String? = nil, details: [String]? = nil, timeHint: String? = nil) {
            self.project = project
            self.update = update
            self.details = details
            self.timeHint = timeHint
            self.status = status
            self.actor = actor
            self.responsibility = responsibility
            self.category = category
            let trimmedTag = tagID?.trimmingCharacters(in: .whitespacesAndNewlines)
            self.tagID = (trimmedTag?.isEmpty == false) ? trimmedTag : nil
            self.evidenceIDs = evidenceIDs
        }

        private enum CodingKeys: String, CodingKey {
            case project, update, details, timeHint, status, scope, actor, responsibility, category, tagID, evidenceIDs
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            project = try c.decode(String.self, forKey: .project)
            update = try c.decode(String.self, forKey: .update)
            details = try c.decodeIfPresent([String].self, forKey: .details)
            timeHint = try c.decodeIfPresent(String.self, forKey: .timeHint)
            status = try c.decode(Status.self, forKey: .status)
            actor = try c.decodeIfPresent(Actor.self, forKey: .actor) ?? .unknown
            if let value = try c.decodeIfPresent(Responsibility.self, forKey: .responsibility) {
                responsibility = value
            } else {
                let legacyScope = try c.decodeIfPresent(LegacyScope.self, forKey: .scope) ?? .unknown
                switch legacyScope {
                case .owned: responsibility = .personalDirect
                case .directed: responsibility = .personalDecision
                case .participated: responsibility = .teamWork
                case .observed: responsibility = .observed
                case .background: responsibility = .background
                case .unknown: responsibility = .unknown
                }
            }
            category = try c.decodeIfPresent(Category.self, forKey: .category) ?? .other
            let rawTag = try c.decodeIfPresent(String.self, forKey: .tagID)?.trimmingCharacters(in: .whitespacesAndNewlines)
            tagID = (rawTag?.isEmpty == false) ? rawTag : nil
            evidenceIDs = try c.decode([String].self, forKey: .evidenceIDs)
        }

        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(project, forKey: .project)
            try c.encode(update, forKey: .update)
            try c.encodeIfPresent(details, forKey: .details)
            try c.encodeIfPresent(timeHint, forKey: .timeHint)
            try c.encode(status, forKey: .status)
            try c.encode(actor, forKey: .actor)
            try c.encode(responsibility, forKey: .responsibility)
            try c.encode(category, forKey: .category)
            try c.encodeIfPresent(tagID, forKey: .tagID)
            try c.encode(evidenceIDs, forKey: .evidenceIDs)
        }

        /// Enforces consistent `(actor, responsibility, status)` combinations.
        static func normalizedAttribution(
            actor: Actor,
            responsibility: Responsibility,
            status: Status
        ) -> (actor: Actor, responsibility: Responsibility, status: Status) {
            let normalizedActor: Actor
            switch responsibility {
            case .personalDirect, .personalDecision:
                normalizedActor = .user
            case .personalDelegated:
                normalizedActor = (actor == .user || actor == .unknown) ? .agent : actor
            case .teamWork, .observed, .background, .unknown:
                normalizedActor = actor
            }
            let normalizedStatus: Status = (responsibility.isPersonalWork && status == .observed) ? .inProgress : status
            return (normalizedActor, responsibility, normalizedStatus)
        }

        /// Human-readable attribution badge combining responsibility and actor cleanly.
        var attributionLabel: String {
            switch responsibility {
            case .personalDirect:
                return "Direct · You"
            case .personalDelegated:
                switch actor {
                case .agent: return "Delegated · Agent"
                case .teammate: return "Delegated · Teammate"
                case .system: return "Delegated · System"
                case .user, .unknown: return "Delegated · Agent"
                }
            case .personalDecision:
                return "Decision · You"
            case .teamWork:
                return actor == .teammate ? "Team · Teammate" : "Team Work"
            case .observed:
                return actor == .unknown ? "Observed" : "Observed · \(actor.title)"
            case .background:
                return actor == .unknown ? "Background" : "Background · \(actor.title)"
            case .unknown:
                return actor == .unknown ? "Unclear" : actor.title
            }
        }

        func effectiveCategory(using rules: ProjectCategoryRules, auditConfig: TimeAuditConfig? = nil) -> Category {
            if let auditConfig {
                return auditConfig.effectiveCategory(for: self, legacyRules: rules)
            }
            return rules.classify(project: project, update: update, fallback: category)
        }

        func effectiveTag(using auditConfig: TimeAuditConfig, legacyRules: ProjectCategoryRules = .empty) -> ActivityTag? {
            auditConfig.classifyReportItem(project: project, update: update, explicitTagID: tagID, legacyRules: legacyRules)
        }
    }

    struct AppSlice: Codable, Equatable, Sendable, Identifiable {
        let appName: String
        let bundleID: String
        let seconds: TimeInterval

        var id: String { bundleID.isEmpty ? appName : bundleID }
    }

    struct TagSlice: Codable, Equatable, Sendable, Identifiable {
        let tagID: String
        let tagName: String
        let colorName: String
        let seconds: TimeInterval

        var id: String { tagID }
    }

    struct ProjectSlice: Codable, Equatable, Sendable, Identifiable {
        let projectKey: String
        let displayName: String
        let appName: String
        let bundleID: String
        let tagID: String?
        let tagName: String?
        let seconds: TimeInterval
        let isBlackBox: Bool

        var id: String { "\(projectKey)|\(tagID ?? "")" }
    }

    struct TimeSnapshot: Codable, Equatable, Sendable {
        let activeSeconds: TimeInterval
        let activeStart: Date?
        let activeEnd: Date?
        let topApps: [AppSlice]
        let tagBreakdown: [TagSlice]?
        let topProjects: [ProjectSlice]?

        init(activeSeconds: TimeInterval,
             activeStart: Date? = nil,
             activeEnd: Date? = nil,
             topApps: [AppSlice] = [],
             tagBreakdown: [TagSlice]? = nil,
             topProjects: [ProjectSlice]? = nil) {
            self.activeSeconds = activeSeconds
            self.activeStart = activeStart
            self.activeEnd = activeEnd
            self.topApps = topApps
            self.tagBreakdown = tagBreakdown
            self.topProjects = topProjects
        }
    }

    struct BudgetStats: Codable, Equatable, Sendable {
        let budgetBytes: Int
        let usedBytes: Int
        let totalCandidateBytes: Int
        let includedCount: Int
        let omittedCount: Int
        let deduplicatedOCRCount: Int

        var wasTruncated: Bool { omittedCount > 0 }
    }

    enum Status: String, Codable, CaseIterable, Sendable {
        case completed, inProgress, blocked, next, observed
        var title: String {
            switch self {
            case .observed: "Observed"
            case .inProgress: "In progress"
            case .completed: "Completed"
            case .blocked: "Blocked"
            case .next: "Next"
            }
        }
    }

    let headline: String?
    let overview: String?
    let items: [Item]
    let nextSteps: [String]?
    /// Set by DaySpool from local SQLite stats, not model-generated.
    let timeSnapshot: TimeSnapshot?
    let budgetStats: BudgetStats?
    let providerLabel: String?
    /// Set by DaySpool from the inputs, not from model-provided metadata.
    let includesFileEvidence: Bool?
    let fileActivitySince: Date?

    init(items: [Item],
         headline: String? = nil,
         overview: String? = nil,
         nextSteps: [String]? = nil,
         timeSnapshot: TimeSnapshot? = nil,
         budgetStats: BudgetStats? = nil,
         providerLabel: String? = nil,
         includesFileEvidence: Bool? = nil,
         fileActivitySince: Date? = nil) {
        self.headline = headline
        self.overview = overview
        self.items = items
        self.nextSteps = nextSteps
        self.timeSnapshot = timeSnapshot
        self.budgetStats = budgetStats
        self.providerLabel = providerLabel
        self.includesFileEvidence = includesFileEvidence
        self.fileActivitySince = fileActivitySince
    }

    func markdown(for period: ReportPeriod,
                  filter: ReportCategoryFilter = .all,
                  categoryRules: ProjectCategoryRules = .empty,
                  auditConfig: TimeAuditConfig? = nil,
                  tagFilterID: String? = nil) -> String {
        let activeTagFilter = tagFilterID.flatMap { id in auditConfig?.tag(forID: id) }
        let filterSuffix: String
        if let activeTagFilter {
            filterSuffix = " · \(activeTagFilter.name)"
        } else if filter != .all {
            filterSuffix = " · \(filter.title)"
        } else {
            filterSuffix = ""
        }
        var parts = ["# \(period.kind.title) Report\(filterSuffix) · \(period.label)"]
        if let headline, !headline.isEmpty {
            parts.append("**\(headline)**")
        }
        if let budgetStats, budgetStats.wasTruncated {
            let budgetKB = budgetStats.budgetBytes / 1024
            let totalKB = max(1, (budgetStats.totalCandidateBytes + 512) / 1024)
            parts.append("> [!WARNING]\n> Evidence exceeded the \(budgetKB) KB budget (total \(totalKB) KB). \(budgetStats.omittedCount) of \(budgetStats.includedCount + budgetStats.omittedCount) records were omitted; some activity may be missing from this summary.")
        }
        if let snap = timeSnapshot, snap.activeSeconds > 0 {
            let totalMins = Int((snap.activeSeconds / 60).rounded())
            let dur = totalMins >= 60 ? "\(totalMins / 60)h \(totalMins % 60)m" : "\(totalMins)m"
            var meta = "Active time: **\(dur)**"
            if let s = snap.activeStart, let e = snap.activeEnd {
                meta += " (\(s.formatted(date: .omitted, time: .shortened)) – \(e.formatted(date: .omitted, time: .shortened)))"
            }
            if let tags = snap.tagBreakdown, !tags.isEmpty {
                let tagSummary = tags.prefix(6).map { slice -> String in
                    let mins = Int((slice.seconds / 60).rounded())
                    let d = mins >= 60 ? "\(mins / 60)h \(mins % 60)m" : "\(mins)m"
                    let pct = Int((slice.seconds / snap.activeSeconds * 100).rounded())
                    return "\(slice.tagName) \(d) (\(pct)%)"
                }.joined(separator: " · ")
                meta += "\n> Time by tag: \(tagSummary)"
            }
            if !snap.topApps.isEmpty {
                let apps = snap.topApps.prefix(5).map { "\($0.appName) \(Int(($0.seconds / 60).rounded()))m" }.joined(separator: " · ")
                meta += "\n> Top apps: \(apps)"
            }
            parts.append("> \(meta)")
        }
        let isFiltered = activeTagFilter != nil || filter != .all
        if !isFiltered, let overview, !overview.isEmpty {
            parts.append("## Overview\n\n\(overview)")
        }

        let visibleItems = items.filter { item in
            if let activeTagFilter {
                let matched = auditConfig.flatMap { item.effectiveTag(using: $0, legacyRules: categoryRules) }
                return matched?.id == activeTagFilter.id
            }
            return filter.matches(item.effectiveCategory(using: categoryRules, auditConfig: auditConfig))
        }

        func formatBadges(for item: Item) -> String {
            var badges: [String] = []
            if let auditConfig, let tag = item.effectiveTag(using: auditConfig, legacyRules: categoryRules) {
                if activeTagFilter == nil {
                    badges.append("[\(tag.name)]")
                }
            } else {
                let cat = item.effectiveCategory(using: categoryRules, auditConfig: auditConfig)
                if filter == .all && cat != .other {
                    badges.append("[\(cat.title)]")
                }
            }
            badges.append("[\(item.attributionLabel)]")
            return badges.joined(separator: " ")
        }

        for status in Status.allCases {
            let matching = visibleItems.filter { $0.status == status && $0.responsibility.isPersonalWork }
            if !matching.isEmpty {
                let blocks = matching.map { item -> String in
                    let hint = item.timeHint.flatMap { $0.isEmpty ? nil : " _(\($0))_" } ?? ""
                    let badges = formatBadges(for: item)
                    let evidence = item.evidenceIDs.joined(separator: ", ")
                    var block = "### \(item.project)\(hint) · \(badges)\n\n\(item.update)"
                    if let details = item.details, !details.isEmpty {
                        block += "\n" + details.map { "- \($0)" }.joined(separator: "\n")
                    }
                    block += "\n\n_Evidence: \(evidence)_"
                    return block
                }
                parts.append("## \(status.title)\n\n" + blocks.joined(separator: "\n\n"))
            }
        }
        let background = visibleItems.filter { !$0.responsibility.isPersonalWork }
        if !background.isEmpty {
            let blocks = background.map { item -> String in
                let hint = item.timeHint.flatMap { $0.isEmpty ? nil : " _(\($0))_" } ?? ""
                let badges = formatBadges(for: item)
                let evidence = item.evidenceIDs.joined(separator: ", ")
                var block = "- **\(item.project)**\(hint) · \(badges): \(item.update)"
                if let details = item.details, !details.isEmpty {
                    block += "\n" + details.map { "  - \($0)" }.joined(separator: "\n")
                }
                if !evidence.isEmpty {
                    block += "\n  _Evidence: \(evidence)_"
                }
                return block
            }
            parts.append("## Background & Observed\n\n" + blocks.joined(separator: "\n"))
        }
        if !isFiltered, let nextSteps, !nextSteps.isEmpty {
            parts.append("## Next Steps & Follow-ups\n\n" + nextSteps.map { "- [ ] \($0)" }.joined(separator: "\n"))
        }
        if visibleItems.isEmpty && (isFiltered || (overview ?? "").isEmpty) {
            let label = activeTagFilter?.name ?? filter.title.lowercased()
            parts.append(!isFiltered
                ? "No supported updates for this period."
                : "No \(label) updates for this period.")
        }
        return parts.joined(separator: "\n\n") + "\n"
    }
}
