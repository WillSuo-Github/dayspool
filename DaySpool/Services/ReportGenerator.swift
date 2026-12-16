import Foundation

struct ReportInput: Encodable, Sendable {
    let detail: String
    let evidenceIDs: [String]
    var includesFileEvidence = false

    private enum CodingKeys: String, CodingKey { case detail, evidenceIDs }
}

struct ReportGenerator {
    private let store: JournalStore
    private let client: any ReportSummarizingClient

    init(store: JournalStore, client: any ReportSummarizingClient) {
        self.store = store
        self.client = client
    }

    init(store: JournalStore, client: CodexCLI) {
        self.store = store
        self.client = client
    }

    @MainActor
    func generate(period: ReportPeriod, language: String, after cutoff: Date = .distantPast,
                  filesSince: Date? = nil) async throws -> ReportContent {
        let evidenceStart = max(period.start, cutoff)
        guard evidenceStart < period.end else { return ReportContent(items: []) }

        var evidence: [ReportInput] = []

        if let dependency = period.kind.dependency {
            let children = try store.reports(kind: dependency, inside: period, after: cutoff)
            let byChild = children.map { child -> [ReportInput] in
                guard let content = child.content else { return [] }
                if content.includesFileEvidence == true {
                    guard let filesSince, let previous = content.fileActivitySince, previous >= filesSince else { return [] }
                }
                return content.items.map { item in
                    var line = "[\(child.period.label)] \(item.status.rawValue) · \(item.project): \(item.update)"
                    if let details = item.details, !details.isEmpty {
                        line += "\n  - " + details.prefix(4).joined(separator: "\n  - ")
                    }
                    return ReportInput(
                        detail: line,
                        evidenceIDs: Array(item.evidenceIDs.prefix(6)),
                        includesFileEvidence: content.includesFileEvidence == true
                    )
                }
            }
            // Give each hour/day a fair round-robin turn before adding deeper items.
            evidence = (0..<10).flatMap { index in
                byChild.compactMap { $0.indices.contains(index) ? $0[index] : nil }
            }

            // For daily reports (especially manual mid-day runs or sparse hourly summaries),
            // enrich with direct high-signal text edits & top sessions from that day.
            if period.kind == .day {
                let existingIDs = Set(evidence.flatMap(\.evidenceIDs))
                let direct = try directEventInputs(start: evidenceStart, end: period.end, kind: period.kind, filesSince: filesSince)
                    .filter { input in !input.evidenceIDs.allSatisfy(existingIDs.contains) }
                evidence.append(contentsOf: direct)
            }
        } else {
            evidence = try directEventInputs(start: evidenceStart, end: period.end, kind: period.kind, filesSince: filesSince)
        }

        let budgetLimit = period.kind == .hour ? 16_000 : 26_000
        var budget = budgetLimit
        var selected: [ReportInput] = []
        for input in evidence {
            let cost = input.detail.utf8.count + input.evidenceIDs.reduce(0) { $0 + $1.utf8.count } + 42
            guard cost <= budget else { continue }
            budget -= cost
            selected.append(input)
        }
        guard !selected.isEmpty else { return ReportContent(items: []) }

        let snapshot = buildTimeSnapshot(start: evidenceStart, end: period.end)
        let timeContext = formatTimeContext(snapshot)
        let output = try await client.summarize(kind: period.kind, input: selected, language: language, timeContext: timeContext)
        let validated = try Self.validate(output, allowed: Set(selected.flatMap(\.evidenceIDs)))
        let containsFiles = selected.contains(where: \.includesFileEvidence)
        return ReportContent(
            items: validated.items,
            headline: validated.headline,
            overview: validated.overview,
            nextSteps: validated.nextSteps,
            timeSnapshot: snapshot,
            providerLabel: client.displayName,
            includesFileEvidence: containsFiles,
            fileActivitySince: containsFiles ? filesSince : nil
        )
    }

    private func directEventInputs(start: Date, end: Date, kind: ReportKind, filesSince: Date?) throws -> [ReportInput] {
        let range = ReportPeriod(kind: kind, start: start, end: end)
        return try store.evidence(for: range, filesSince: filesSince).compactMap { event in
            let begin = max(event.start, start)
            let finish = min(event.end, end)
            if event.kind == .file {
                guard let change = event.fileChange, change.action != .incomplete else { return nil }
                return ReportInput(
                    detail: "\(begin.formatted(date: .omitted, time: .shortened)) · observed file event · \(change.action.title): \(Self.redact(change.name).prefix(180))",
                    evidenceIDs: [event.id],
                    includesFileEvidence: true
                )
            }
            let context = Self.redact(event.window.isEmpty ? event.appName : "\(event.appName) / \(event.window)")
            let duration = event.kind == .activity ? " · \(max(0, Int(finish.timeIntervalSince(begin))))s" : ""
            let bodyText = event.structuredOCR?.reportSummaryText ?? event.body
            let excerpt = Self.redact(bodyText).prefix(900)
            let detail = excerpt.isEmpty
                ? "\(begin.formatted(date: .omitted, time: .shortened)) · \(event.kind.rawValue) · \(context)\(duration)"
                : "\(begin.formatted(date: .omitted, time: .shortened)) · \(event.kind.rawValue) · \(context)\(duration)\n\(excerpt)"
            return ReportInput(detail: detail, evidenceIDs: [event.id])
        }
    }

    private func buildTimeSnapshot(start: Date, end: Date) -> ReportContent.TimeSnapshot? {
        let interval = DateInterval(start: start, end: end)
        guard let sessions = try? store.queryEvents(in: interval, kinds: [.activity], limit: 4000, offset: 0),
              !sessions.isEmpty else { return nil }
        var totalSeconds: TimeInterval = 0
        var firstStart: Date?
        var lastEnd: Date?
        var byApp: [String: (name: String, bundle: String, seconds: TimeInterval)] = [:]

        for session in sessions {
            let s = max(session.start, start)
            let e = min(max(session.end, session.start), end)
            let dur = max(0, e.timeIntervalSince(s))
            totalSeconds += dur
            if firstStart == nil || s < firstStart! { firstStart = s }
            if lastEnd == nil || e > lastEnd! { lastEnd = e }
            let key = session.bundleID.isEmpty ? session.appName : session.bundleID
            var entry = byApp[key] ?? (session.appName, session.bundleID, 0)
            entry.seconds += dur
            if !session.appName.isEmpty { entry.name = session.appName }
            byApp[key] = entry
        }
        guard totalSeconds > 0 else { return nil }
        let topApps = byApp.values
            .filter { $0.seconds >= 15 }
            .sorted { $0.seconds > $1.seconds }
            .prefix(8)
            .map { ReportContent.AppSlice(appName: $0.name, bundleID: $0.bundle, seconds: $0.seconds) }
        return ReportContent.TimeSnapshot(
            activeSeconds: totalSeconds,
            activeStart: firstStart,
            activeEnd: lastEnd,
            topApps: Array(topApps)
        )
    }

    private func formatTimeContext(_ snapshot: ReportContent.TimeSnapshot?) -> String? {
        guard let snapshot, snapshot.activeSeconds > 0 else { return nil }
        let mins = Int((snapshot.activeSeconds / 60).rounded())
        let durStr = mins >= 60 ? "\(mins / 60)h \(mins % 60)m" : "\(mins)m"
        var parts = ["Total active time: \(durStr)"]
        if let s = snapshot.activeStart, let e = snapshot.activeEnd {
            parts.append("Active span: \(s.formatted(date: .omitted, time: .shortened))–\(e.formatted(date: .omitted, time: .shortened))")
        }
        if !snapshot.topApps.isEmpty {
            let apps = snapshot.topApps.prefix(6).map { "\($0.appName) (\(Int(($0.seconds / 60).rounded()))m)" }.joined(separator: ", ")
            parts.append("Top apps: \(apps)")
        }
        return parts.joined(separator: " | ")
    }

    private static let credentialLine = try! NSRegularExpression(
        pattern: #"(?i)-----BEGIN .*PRIVATE KEY|\b(?:authorization|password|passwd|api[ _-]?key|access[ _-]?token|client[ _-]?secret)\s*[:=]|\bbearer\s+\S+|\b(?:sk-[a-z0-9_-]{10,}|gh[pousr]_[a-z0-9_]{10,}|AKIA[A-Z0-9]{16})\b|https?://\S+\?\S*(?:token|signature|sig|key|code)="#
    )

    static func redact(_ text: String) -> String {
        if text.contains("PRIVATE KEY-----") { return "[redacted key material]" }
        return text.components(separatedBy: .newlines).map { line in
            let range = NSRange(line.startIndex..<line.endIndex, in: line)
            return credentialLine.firstMatch(in: line, range: range) == nil ? line : "[redacted credential line]"
        }.joined(separator: "\n")
    }

    static func validate(_ output: ReportContent, allowed: Set<String>) throws -> ReportContent {
        guard output.items.count <= 15 else { throw CodexCLI.Failure.invalidReport }
        let items = output.items.compactMap { item -> ReportContent.Item? in
            let ids = item.evidenceIDs.filter(allowed.contains)
            guard !ids.isEmpty,
                  !item.project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.update.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            var seen: Set<String> = []
            let cleanDetails = (item.details ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(8)
                .map { String($0.prefix(320)) }
            let cleanHint = item.timeHint?.trimmingCharacters(in: .whitespacesAndNewlines)
            return .init(
                project: String(item.project.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)),
                update: String(item.update.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_200)),
                status: item.status,
                evidenceIDs: Array(ids.filter { seen.insert($0).inserted }.prefix(10)),
                details: cleanDetails.isEmpty ? nil : Array(cleanDetails),
                timeHint: (cleanHint?.isEmpty == false) ? String(cleanHint!.prefix(60)) : nil
            )
        }
        if items.isEmpty && !output.items.isEmpty { throw CodexCLI.Failure.invalidReport }
        let cleanHeadline = output.headline?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanOverview = output.overview?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanNextSteps = (output.nextSteps ?? [])
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(8)
            .map { String($0.prefix(320)) }
        return ReportContent(
            items: items,
            headline: (cleanHeadline?.isEmpty == false) ? String(cleanHeadline!.prefix(180)) : nil,
            overview: (cleanOverview?.isEmpty == false) ? String(cleanOverview!.prefix(1_400)) : nil,
            nextSteps: cleanNextSteps.isEmpty ? nil : Array(cleanNextSteps)
        )
    }
}
