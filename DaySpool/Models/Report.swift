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

struct ReportContent: Codable, Equatable, Sendable {
    enum Actor: String, Codable, CaseIterable, Sendable {
        case user, agent, teammate, system, unknown
    }

    enum Responsibility: String, Codable, CaseIterable, Sendable {
        case personalDirect, personalDelegated, personalDecision, teamWork, observed, background, unknown
        var title: String {
            switch self { case .personalDirect: "My direct work"; case .personalDelegated: "My delegated work"; case .personalDecision: "My decision"; case .teamWork: "Team work"; case .observed: "Observed"; case .background: "Background"; case .unknown: "Unclear responsibility" }
        }
        var isPersonalWork: Bool { self == .personalDirect || self == .personalDelegated || self == .personalDecision }
    }

    enum Scope: String, Codable, CaseIterable, Sendable {
        case owned, directed, participated, observed, background, unknown
        var title: String {
            switch self { case .owned: "My work"; case .directed: "Directed / decided"; case .participated: "Participated"; case .observed: "Observed"; case .background: "Background"; case .unknown: "Unclear ownership" }
        }
        var isPersonalWork: Bool { self == .owned || self == .directed || self == .participated }
    }

    struct Item: Codable, Equatable, Sendable {
        let project: String
        let update: String
        let details: [String]?
        let timeHint: String?
        let status: Status
        let scope: Scope
        let actor: Actor
        let responsibility: Responsibility
        let evidenceIDs: [String]

        init(project: String, update: String, status: Status, evidenceIDs: [String], scope: Scope = .unknown,
             actor: Actor = .unknown, responsibility: Responsibility = .unknown,
             details: [String]? = nil, timeHint: String? = nil) {
            self.project = project
            self.update = update
            self.details = details
            self.timeHint = timeHint
            self.status = status
            self.scope = scope
            self.actor = actor
            self.responsibility = responsibility
            self.evidenceIDs = evidenceIDs
        }
        private enum CodingKeys: String, CodingKey { case project, update, details, timeHint, status, scope, actor, responsibility, evidenceIDs }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            project = try c.decode(String.self, forKey: .project)
            update = try c.decode(String.self, forKey: .update)
            details = try c.decodeIfPresent([String].self, forKey: .details)
            timeHint = try c.decodeIfPresent(String.self, forKey: .timeHint)
            status = try c.decode(Status.self, forKey: .status)
            scope = try c.decodeIfPresent(Scope.self, forKey: .scope) ?? .unknown
            actor = try c.decodeIfPresent(Actor.self, forKey: .actor) ?? .unknown
            if let value = try c.decodeIfPresent(Responsibility.self, forKey: .responsibility) {
                responsibility = value
            } else {
                switch scope { case .owned: responsibility = .personalDirect; case .directed: responsibility = .personalDecision; case .participated: responsibility = .teamWork; case .observed: responsibility = .observed; case .background: responsibility = .background; case .unknown: responsibility = .unknown }
            }
            evidenceIDs = try c.decode([String].self, forKey: .evidenceIDs)
        }
    }

    struct AppSlice: Codable, Equatable, Sendable, Identifiable {
        let appName: String
        let bundleID: String
        let seconds: TimeInterval

        var id: String { bundleID.isEmpty ? appName : bundleID }
    }

    struct TimeSnapshot: Codable, Equatable, Sendable {
        let activeSeconds: TimeInterval
        let activeStart: Date?
        let activeEnd: Date?
        let topApps: [AppSlice]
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

    func markdown(for period: ReportPeriod) -> String {
        var parts = ["# \(period.kind.title) Report · \(period.label)"]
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
            if !snap.topApps.isEmpty {
                let apps = snap.topApps.prefix(5).map { "\($0.appName) \(Int(($0.seconds / 60).rounded()))m" }.joined(separator: " · ")
                meta += " · Top apps: \(apps)"
            }
            parts.append("> \(meta)")
        }
        if let overview, !overview.isEmpty {
            parts.append("## Overview\n\n\(overview)")
        }
        for status in Status.allCases {
            let matching = items.filter { $0.status == status && $0.responsibility.isPersonalWork }
            if !matching.isEmpty {
                let blocks = matching.map { item -> String in
                    let hint = item.timeHint.flatMap { $0.isEmpty ? nil : " _(\($0))_" } ?? ""
                    let evidence = item.evidenceIDs.joined(separator: ", ")
                    var block = "### \(item.project)\(hint)\n\n\(item.update)"
                    if let details = item.details, !details.isEmpty {
                        block += "\n" + details.map { "- \($0)" }.joined(separator: "\n")
                    }
                    block += "\n\n_Evidence: \(evidence)_"
                    return block
                }
                parts.append("## \(status.title)\n\n" + blocks.joined(separator: "\n\n"))
            }
        }
        let background = items.filter { !$0.responsibility.isPersonalWork }
        if !background.isEmpty {
            parts.append("## Background observed\n\n" + background.map { "- **\($0.project)** · \($0.update)" }.joined(separator: "\n"))
        }
        if let nextSteps, !nextSteps.isEmpty {
            parts.append("## Next Steps & Follow-ups\n\n" + nextSteps.map { "- [ ] \($0)" }.joined(separator: "\n"))
        }
        if items.isEmpty && (overview ?? "").isEmpty {
            parts.append("No supported updates for this period.")
        }
        return parts.joined(separator: "\n\n") + "\n"
    }
}
