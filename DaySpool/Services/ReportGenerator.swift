import Foundation

struct ReportInput: Encodable, Sendable {
    let detail: String
    let evidenceIDs: [String]
    var includesFileEvidence = false

    private enum CodingKeys: String, CodingKey { case detail, evidenceIDs }
}

struct ReportGenerator {
    static let defaultBudgetBytes = 500 * 1024

    private let store: JournalStore
    private let client: any ReportSummarizingClient
    private let budgetBytes: Int
    private let categoryRules: ProjectCategoryRules
    private let auditConfig: TimeAuditConfig

    init(store: JournalStore, client: any ReportSummarizingClient,
         budgetBytes: Int = ReportGenerator.defaultBudgetBytes,
         categoryRules: ProjectCategoryRules = .empty,
         auditConfig: TimeAuditConfig = .defaultConfig()) {
        self.store = store
        self.client = client
        self.budgetBytes = budgetBytes
        self.categoryRules = categoryRules
        self.auditConfig = auditConfig
    }

    init(store: JournalStore, client: CodexCLI,
         budgetBytes: Int = ReportGenerator.defaultBudgetBytes,
         categoryRules: ProjectCategoryRules = .empty,
         auditConfig: TimeAuditConfig = .defaultConfig()) {
        self.store = store
        self.client = client
        self.budgetBytes = budgetBytes
        self.categoryRules = categoryRules
        self.auditConfig = auditConfig
    }

    @MainActor
    func generate(period: ReportPeriod, language: String, after cutoff: Date = .distantPast,
                  filesSince: Date? = nil) async throws -> ReportContent {
        let evidenceStart = max(period.start, cutoff)
        guard evidenceStart < period.end else { return ReportContent(items: []) }

        let evidence: [ReportInput]
        var deduplicatedOCRCount = 0

        if let dependency = period.kind.dependency {
            let children = try store.reports(kind: dependency, inside: period, after: cutoff)
            let byChild = children.map { child -> [ReportInput] in
                guard let content = child.content else { return [] }
                if content.includesFileEvidence == true {
                    guard let filesSince, let previous = content.fileActivitySince, previous >= filesSince else { return [] }
                }
                var entries: [ReportInput] = []
                for item in content.items {
                    let effectiveCategory = item.effectiveCategory(using: categoryRules, auditConfig: auditConfig)
                    let tagToken = item.effectiveTag(using: auditConfig, legacyRules: categoryRules).map { " tag=\($0.id)" } ?? ""
                    let hint = item.timeHint.flatMap { $0.isEmpty ? nil : " (\($0))" } ?? ""
                    var line = "[\(child.period.label)\(hint)] status=\(item.status.rawValue) category=\(effectiveCategory.rawValue)\(tagToken) actor=\(item.actor.rawValue) responsibility=\(item.responsibility.rawValue) · \(item.project): \(item.update)"
                    if let details = item.details, !details.isEmpty {
                        line += "\n  - " + details.prefix(6).joined(separator: "\n  - ")
                    }
                    entries.append(ReportInput(
                        detail: line,
                        evidenceIDs: Array(item.evidenceIDs.prefix(8)),
                        includesFileEvidence: content.includesFileEvidence == true
                    ))
                }
                return entries
            }
            // Round-robin across child days so every day in the week is represented fairly.
            evidence = (0..<15).flatMap { index in
                byChild.compactMap { $0.indices.contains(index) ? $0[index] : nil }
            }
        } else {
            let (inputs, deduped) = try directEventInputs(start: evidenceStart, end: period.end, kind: period.kind, filesSince: filesSince)
            evidence = inputs
            deduplicatedOCRCount = deduped
        }

        var remaining = budgetBytes
        var usedBytes = 0
        var totalCandidateBytes = 0
        var selected: [ReportInput] = []
        var omittedCount = 0

        for input in evidence {
            let cost = input.detail.utf8.count + input.evidenceIDs.reduce(0) { $0 + $1.utf8.count } + 42
            totalCandidateBytes += cost
            if cost <= remaining {
                remaining -= cost
                usedBytes += cost
                selected.append(input)
            } else {
                omittedCount += 1
            }
        }
        guard !selected.isEmpty else {
            if omittedCount > 0 {
                return ReportContent(
                    items: [],
                    budgetStats: ReportContent.BudgetStats(
                        budgetBytes: budgetBytes,
                        usedBytes: 0,
                        totalCandidateBytes: totalCandidateBytes,
                        includedCount: 0,
                        omittedCount: omittedCount,
                        deduplicatedOCRCount: deduplicatedOCRCount
                    )
                )
            }
            return ReportContent(items: [])
        }

        let budgetStats = ReportContent.BudgetStats(
            budgetBytes: budgetBytes,
            usedBytes: usedBytes,
            totalCandidateBytes: totalCandidateBytes,
            includedCount: selected.count,
            omittedCount: omittedCount,
            deduplicatedOCRCount: deduplicatedOCRCount
        )

        let snapshot = buildTimeSnapshot(start: evidenceStart, end: period.end)
        let timeContext = formatTimeContext(snapshot)
        let output = try await client.summarize(kind: period.kind, input: selected, language: language,
                                                timeContext: timeContext, categoryRules: categoryRules, auditConfig: auditConfig)
        let validated = try Self.validate(output, allowed: Set(selected.flatMap(\.evidenceIDs)),
                                          categoryRules: categoryRules, auditConfig: auditConfig)
        let containsFiles = selected.contains(where: \.includesFileEvidence)
        return ReportContent(
            items: validated.items,
            headline: validated.headline,
            overview: validated.overview,
            nextSteps: validated.nextSteps,
            timeSnapshot: snapshot,
            budgetStats: budgetStats,
            providerLabel: client.displayName,
            includesFileEvidence: containsFiles,
            fileActivitySince: containsFiles ? filesSince : nil
        )
    }

    private func directEventInputs(start: Date, end: Date, kind: ReportKind, filesSince: Date?) throws -> ([ReportInput], Int) {
        let range = ReportPeriod(kind: kind, start: start, end: end)
        let rawEvents = try store.evidence(for: range, filesSince: filesSince)
        let (events, dedupedOCR) = Self.deduplicateOverlappingOCR(rawEvents)
        let inputs: [ReportInput] = events.compactMap { event in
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
            let excerpt = Self.redact(bodyText)
            let detail = excerpt.isEmpty
                ? "\(begin.formatted(date: .omitted, time: .shortened)) · \(event.kind.rawValue) · \(context)\(duration)"
                : "\(begin.formatted(date: .omitted, time: .shortened)) · \(event.kind.rawValue) · \(context)\(duration)\n\(excerpt)"
            return ReportInput(detail: detail, evidenceIDs: [event.id])
        }
        return (inputs, dedupedOCR)
    }

    /// Removes earlier OCR snapshots from the same app + window when a later snapshot
    /// retains >= 70% of the same non-empty lines (e.g. a chat thread scrolling a few lines).
    /// Preserves the caller's priority ordering on the surviving events.
    static func deduplicateOverlappingOCR(_ events: [JournalEvent]) -> ([JournalEvent], Int) {
        let ocrsChronological = events.filter { $0.kind == .ocr }.sorted { $0.start < $1.start }
        guard ocrsChronological.count > 1 else { return (events, 0) }

        var lastKeptByWindow: [String: (id: String, lines: Set<String>)] = [:]
        var droppedIDs = Set<String>()

        for ocr in ocrsChronological {
            let key = "\(ocr.bundleID)|\(ocr.window)"
            let text = ocr.structuredOCR?.reportSummaryText ?? ocr.body
            let lines = Set(
                text.components(separatedBy: .newlines)
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { $0.count >= 4 }
            )
            guard !lines.isEmpty else { continue }
            if let prev = lastKeptByWindow[key], !prev.lines.isEmpty {
                let shared = prev.lines.intersection(lines).count
                let overlap = Double(shared) / Double(min(prev.lines.count, lines.count))
                if overlap >= 0.70 {
                    // Supersede the earlier near-duplicate snapshot with the newer one.
                    droppedIDs.insert(prev.id)
                }
            }
            lastKeptByWindow[key] = (ocr.id, lines)
        }

        guard !droppedIDs.isEmpty else { return (events, 0) }
        return (events.filter { !droppedIDs.contains($0.id) }, droppedIDs.count)
    }

    private func buildTimeSnapshot(start: Date, end: Date) -> ReportContent.TimeSnapshot? {
        let interval = DateInterval(start: start, end: end)
        // Unbounded lightweight activity projection so multi-day/weekly reports are never truncated at 4000 rows.
        guard let sessions = try? store.activitySamples(in: interval),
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
        let breakdown = TimeBreakdownEngine.compute(
            samples: sessions,
            in: interval,
            config: auditConfig,
            legacyRules: categoryRules
        )
        return ReportContent.TimeSnapshot(
            activeSeconds: totalSeconds,
            activeStart: firstStart,
            activeEnd: lastEnd,
            topApps: Array(topApps),
            tagBreakdown: breakdown.tagSlices.isEmpty ? nil : breakdown.tagSlices,
            topProjects: breakdown.projectSlices.isEmpty ? nil : Array(breakdown.projectSlices.prefix(12))
        )
    }

    private func formatTimeContext(_ snapshot: ReportContent.TimeSnapshot?) -> String? {
        guard let snapshot, snapshot.activeSeconds > 0 else { return nil }
        let mins = Int((snapshot.activeSeconds / 60).rounded())
        let durStr = mins >= 60 ? "\(mins / 60)h \(mins % 60)m" : "\(mins)m"
        var lines: [String] = []
        var header = ["Total active time: \(durStr)"]
        if let s = snapshot.activeStart, let e = snapshot.activeEnd {
            header.append("Active span: \(s.formatted(date: .omitted, time: .shortened))–\(e.formatted(date: .omitted, time: .shortened))")
        }
        if !snapshot.topApps.isEmpty {
            let apps = snapshot.topApps.prefix(6).map { "\($0.appName) (\(Int(($0.seconds / 60).rounded()))m)" }.joined(separator: ", ")
            header.append("Top apps: \(apps)")
        }
        lines.append(header.joined(separator: " | "))
        if let tags = snapshot.tagBreakdown, !tags.isEmpty {
            let tagParts = tags.prefix(8).map { slice -> String in
                let m = Int((slice.seconds / 60).rounded())
                let d = m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
                let pct = Int((slice.seconds / snapshot.activeSeconds * 100).rounded())
                return "\(slice.tagName) \(d) (\(pct)%)"
            }.joined(separator: ", ")
            lines.append("Exact time by tag: \(tagParts)")
        }
        if let projects = snapshot.topProjects, !projects.isEmpty {
            let projParts = projects.prefix(10).map { p -> String in
                let m = Int((p.seconds / 60).rounded())
                let d = m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
                let tagNote = p.tagName.map { " [\($0)]" } ?? ""
                return "\(p.displayName)\(tagNote) \(d)"
            }.joined(separator: ", ")
            lines.append("Exact top projects/windows: \(projParts)")
        }
        return lines.joined(separator: "\n")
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

    static func validate(_ output: ReportContent, allowed: Set<String>,
                         categoryRules: ProjectCategoryRules = .empty,
                         auditConfig: TimeAuditConfig = .defaultConfig()) throws -> ReportContent {
        guard output.items.count <= 15 else { throw CodexCLI.Failure.invalidReport }
        let items = output.items.compactMap { item -> ReportContent.Item? in
            let ids = item.evidenceIDs.filter(allowed.contains)
            guard !ids.isEmpty,
                  !item.project.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !item.update.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            var seen: Set<String> = []
            let cleanDetails: [String] = (item.details ?? [])
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
                .prefix(8)
                .map { String($0.prefix(320)) }
            let cleanHint = item.timeHint?.trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanProject = String(item.project.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
            let cleanUpdate = String(item.update.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_200))
            let cleanEvidence = Array(ids.filter { seen.insert($0).inserted }.prefix(10))
            let normalized = ReportContent.Item.normalizedAttribution(
                actor: item.actor,
                responsibility: item.responsibility,
                status: item.status
            )
            let matchedTag = auditConfig.classifyReportItem(
                project: cleanProject,
                update: cleanUpdate,
                explicitTagID: item.tagID,
                legacyRules: categoryRules
            )
            let resolvedCategory = matchedTag?.category ?? categoryRules.classify(
                project: cleanProject,
                update: cleanUpdate,
                fallback: item.category
            )
            return ReportContent.Item(
                project: cleanProject,
                update: cleanUpdate,
                status: normalized.status,
                evidenceIDs: cleanEvidence,
                actor: normalized.actor,
                responsibility: normalized.responsibility,
                category: resolvedCategory,
                tagID: matchedTag?.id,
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
