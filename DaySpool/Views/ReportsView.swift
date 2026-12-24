import SwiftUI
import UniformTypeIdentifiers

struct ReportsView: View {
    let model: DaySpoolModel
    let kind: ReportKind
    @Binding var selectedID: String?
    @State private var showingExport = false
    @State private var document = MarkdownDocument()
    @State private var fileName = "DaySpool"
    @State private var exportError: String?
    @State private var evidence: JournalEvent?
    @State private var categoryFilter: ReportCategoryFilter = .all
    @State private var selectedTagFilterID: String? = nil

    private var reports: [StoredReport] {
        model.reportList.filter { $0.period.kind == kind }
    }

    private var failedCount: Int {
        model.reportList.filter { $0.state == .failed }.count
    }

    var body: some View {
        let selected = reports.first { $0.id == selectedID }
        VStack(spacing: 0) {
            actionHeader
            Divider()

            if let message = model.statusMessage {
                HStack(spacing: 8) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(.orange)
                    Text(message)
                        .font(.callout)
                        .lineLimit(2)
                    Spacer()
                    Button("Dismiss") { model.dismissStatusMessage() }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.08))
                Divider()
            }

            if reports.isEmpty {
                emptyReportsState
            } else {
                HSplitView {
                    List(reports, selection: $selectedID) { report in
                        reportListRow(report)
                            .tag(report.id)
                            .contextMenu {
                                if model.codexEnabled && model.isProviderReady {
                                    Button("Regenerate Report") {
                                        model.regenerateReport(report)
                                    }
                                    .disabled(model.generating)
                                }
                                Button("Delete Report", role: .destructive) {
                                    if selectedID == report.id { selectedID = nil }
                                    model.deleteReport(report)
                                }
                            }
                    }
                    .listStyle(.inset)
                    .frame(minWidth: 230, idealWidth: 275, maxWidth: 330)

                    if let selected {
                        reportDetail(selected)
                            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView(
                            "Select a Report",
                            systemImage: "doc.text.magnifyingglass",
                            description: Text("Pick a generated summary to read its overview, key workstreams, and source records.")
                        )
                        .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(nsColor: .windowBackgroundColor))
                    }
                }
            }
        }
        .navigationTitle("\(kind.title) Reports")
        .onChange(of: kind, initial: true) {
            if !reports.contains(where: { $0.id == selectedID }) {
                selectedID = reports.first?.id
            }
        }
        .onChange(of: reports.first?.id) {
            if selectedID == nil { selectedID = reports.first?.id }
        }
        .sheet(item: $evidence) { event in
            VStack(spacing: 0) {
                HStack {
                    Label("Source Record", systemImage: event.kind.icon)
                        .font(.headline)
                    Spacer()
                    Button("Done") { evidence = nil }
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                Divider()
                EventDetailView(event: event, model: model)
            }
            .frame(width: 580, height: 440)
        }
        .fileExporter(isPresented: $showingExport, document: document, contentType: MarkdownDocument.contentType,
                      defaultFilename: fileName) { result in
            if case let .failure(error) = result { exportError = error.localizedDescription }
        }
        .alert("Couldn’t export report", isPresented: Binding(
            get: { exportError != nil }, set: { if !$0 { exportError = nil } }
        )) { Button("OK") { exportError = nil } } message: { Text(exportError ?? "") }
    }

    // MARK: - Top Action Header

    private var actionHeader: some View {
        HStack(spacing: 12) {
            if model.generating {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Generating with \(model.activeProviderLabel)…")
                        .font(.callout.weight(.medium))
                }
            } else {
                Menu {
                    ForEach(ReportProviderKind.allCases) { provider in
                        Button {
                            model.switchReportProvider(provider)
                        } label: {
                            HStack {
                                Text(provider.title)
                                if provider == model.reportProviderKind {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    StatusPill(
                        text: model.codexEnabled
                            ? (model.isProviderReady ? model.activeProviderLabel : "\(model.reportProviderKind.shortTitle) Needs Setup")
                            : "AI Reports Off · \(model.reportProviderKind.shortTitle)",
                        icon: model.codexEnabled
                            ? (model.isProviderReady ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            : "sparkles",
                        tint: model.codexEnabled ? (model.isProviderReady ? .green : .orange) : .secondary
                    )
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Switch active AI report provider")
            }

            Spacer()

            if model.codexEnabled {
                if failedCount > 0 {
                    Button {
                        model.retryReports()
                    } label: {
                        Label("Retry Failed (\(failedCount))", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(model.generating || !model.isProviderReady)
                }

                primaryGenerateButton
            } else {
                SettingsLink {
                    Label("Configure AI Provider", systemImage: "gearshape")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    @ViewBuilder
    private var primaryGenerateButton: some View {
        switch kind {
        case .hour:
            EmptyView()
        case .day:
            Button {
                model.generateManualDayReport(for: Date())
            } label: {
                Label("Summarize Today", systemImage: "sparkles")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(model.generating || !model.isProviderReady)
        case .week:
            Button {
                model.generateManualWeekReport(for: Date())
            } label: {
                Label("Summarize This Week", systemImage: "sparkles")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(model.generating || !model.isProviderReady)
        }
    }

    // MARK: - Empty State

    private var emptyReportsState: some View {
        VStack(spacing: 16) {
            ContentUnavailableView(
                "No \(kind.title) Reports Yet",
                systemImage: "sparkles.rectangle.stack",
                description: Text(model.codexEnabled
                    ? "Reports are queued automatically when a period with recorded activity ends, or you can generate one right now."
                    : "Choose an AI provider (Codex CLI, Claude CLI, agy CLI, OpenAI, DeepSeek, Anthropic, Gemini, or local Ollama) in Settings to generate rich reports.")
            )
            if model.codexEnabled {
                primaryGenerateButton
            } else {
                SettingsLink {
                    Label("Open AI Report Settings", systemImage: "gearshape")
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - List Row

    private func reportListRow(_ report: StoredReport) -> some View {
        let isGenerating = model.generating && model.generatingPeriodID == report.period.id
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline) {
                Text(report.period.label)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if report.period.isManual {
                    Text("Manual")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                }
            }

            if let headline = report.content?.headline, !headline.isEmpty {
                Text(verbatim: headline)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            HStack(spacing: 6) {
                if isGenerating {
                    ProgressView().controlSize(.mini)
                    Text("Generating…")
                        .font(.caption)
                        .foregroundStyle(.blue)
                } else {
                    switch report.state {
                    case .ready:
                        let count = report.content?.items.count ?? 0
                        Label(count == 0 ? "No updates" : "\(count) \(count == 1 ? "workstream" : "workstreams")",
                              systemImage: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    case .pending:
                        Label("Queued", systemImage: "clock")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    case .failed:
                        Label("Needs retry", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                Spacer()
                if let stats = report.content?.budgetStats, stats.wasTruncated {
                    HStack(spacing: 3) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 9))
                        Text("Over Budget")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.orange.opacity(0.14), in: Capsule())
                    .help("Evidence exceeded the \(max(1, stats.budgetBytes / 1024)) KB budget; \(stats.omittedCount) records omitted.")
                }
            }
        }
        .padding(.vertical, 5)
    }

    // MARK: - Report Detail

    @ViewBuilder
    private func reportDetail(_ report: StoredReport) -> some View {
        if let content = report.content {
            let rules = model.projectCategoryRules
            let auditConfig = model.timeAuditConfig
            let workCount = content.items.filter { $0.effectiveCategory(using: rules, auditConfig: auditConfig) == .work }.count
            let personalCount = content.items.filter { $0.effectiveCategory(using: rules, auditConfig: auditConfig) == .personal }.count
            let presentTagCounts: [(tag: ActivityTag, count: Int)] = auditConfig.sortedTags.compactMap { tag in
                let count = content.items.filter { $0.effectiveTag(using: auditConfig, legacyRules: rules)?.id == tag.id }.count
                return count > 0 ? (tag, count) : nil
            }
            let showCategoryBar = workCount > 0 || personalCount > 0 || !presentTagCounts.isEmpty || !rules.isEmpty
            let activeTagFilter = selectedTagFilterID.flatMap { id in presentTagCounts.first(where: { $0.tag.id == id })?.tag }
            let activeFilter = (showCategoryBar && activeTagFilter == nil) ? categoryFilter : .all
            let visibleItems = content.items.filter { item in
                if let activeTagFilter {
                    return item.effectiveTag(using: auditConfig, legacyRules: rules)?.id == activeTagFilter.id
                }
                return activeFilter.matches(item.effectiveCategory(using: rules, auditConfig: auditConfig))
            }
            let exportMarkdown = content.markdown(
                for: report.period,
                filter: activeFilter,
                categoryRules: rules,
                auditConfig: auditConfig,
                tagFilterID: activeTagFilter?.id
            )
            let copyLabel: String = if let activeTagFilter {
                "Copy \(activeTagFilter.name)"
            } else if activeFilter != .all {
                "Copy \(activeFilter.title)"
            } else {
                "Copy Markdown"
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Header + Executive Summary Card
                    SurfaceCard(padding: 20) {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack(alignment: .top, spacing: 14) {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 8) {
                                        StatusPill(text: "\(report.period.kind.title) Summary", icon: "sparkles", tint: .accentColor)
                                        if let provider = content.providerLabel, !provider.isEmpty {
                                            StatusPill(text: provider, tint: .secondary)
                                        }
                                        if report.period.isManual {
                                            StatusPill(text: "Manual", icon: "hand.tap", tint: .secondary)
                                        }
                                        if let stats = content.budgetStats {
                                            let budgetKB = max(1, stats.budgetBytes / 1024)
                                            let usedKB = max(1, (stats.usedBytes + 512) / 1024)
                                            if stats.wasTruncated {
                                                StatusPill(
                                                    text: "Over \(budgetKB) KB Budget",
                                                    icon: "exclamationmark.triangle.fill",
                                                    tint: .orange
                                                )
                                            } else {
                                                StatusPill(
                                                    text: "\(usedKB) / \(budgetKB) KB",
                                                    icon: "checkmark.shield",
                                                    tint: .secondary
                                                )
                                                .help(
                                                    stats.deduplicatedOCRCount > 0
                                                        ? "Complete evidence (\(stats.includedCount) records; \(stats.deduplicatedOCRCount) overlapping OCR captures deduplicated)."
                                                        : "Complete evidence (\(stats.includedCount) records included within the \(budgetKB) KB budget)."
                                                )
                                            }
                                        }
                                    }
                                    Text(report.period.label)
                                        .font(.title2.weight(.semibold))
                                    if let headline = content.headline, !headline.isEmpty {
                                        Text(verbatim: headline)
                                            .font(.headline)
                                            .foregroundStyle(.primary.opacity(0.9))
                                            .textSelection(.enabled)
                                    }
                                }
                                Spacer()
                                HStack(spacing: 8) {
                                    CopyButton(
                                        text: exportMarkdown,
                                        label: copyLabel
                                    )
                                    Button {
                                        document = MarkdownDocument(text: exportMarkdown)
                                        let suffix = activeTagFilter.map { "-\($0.id)" } ?? (activeFilter == .all ? "" : "-\(activeFilter.rawValue)")
                                        fileName = "DaySpool-\(report.period.kind.rawValue)\(suffix)-\(Int(report.period.start.timeIntervalSince1970))"
                                        showingExport = true
                                    } label: {
                                        Label("Export…", systemImage: "square.and.arrow.up")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)

                                    if model.codexEnabled && model.isProviderReady {
                                        Button {
                                            model.regenerateReport(report)
                                        } label: {
                                            Image(systemName: "arrow.clockwise")
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.small)
                                        .disabled(model.generating)
                                        .help("Regenerate with \(model.activeProviderLabel)")
                                    }
                                }
                            }

                            if let snap = content.timeSnapshot, snap.activeSeconds > 0 {
                                Divider()
                                timeSnapshotStrip(snap)
                            }

                            if let overview = content.overview, !overview.isEmpty {
                                Divider()
                                Text(verbatim: overview)
                                    .font(.body)
                                    .lineSpacing(4)
                                    .foregroundStyle(.primary.opacity(0.92))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else if content.headline == nil && !content.items.isEmpty {
                                HStack(spacing: 8) {
                                    Text("\(content.items.count) \(content.items.count == 1 ? "update" : "updates") grounded in recorded evidence")
                                        .font(.callout)
                                        .foregroundStyle(.secondary)
                                    if model.codexEnabled && model.isProviderReady {
                                        Text("· Click ↻ to upgrade this summary with the richer format")
                                            .font(.caption)
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                    }

                    if let stats = content.budgetStats, stats.wasTruncated {
                        budgetTruncationBanner(stats)
                    }

                    if showCategoryBar {
                        categoryFilterBar(
                            total: content.items.count,
                            work: workCount,
                            personal: personalCount,
                            tagCounts: presentTagCounts
                        )
                    }

                    if visibleItems.isEmpty && (activeTagFilter != nil || activeFilter != .all || (content.overview ?? "").isEmpty) {
                        SurfaceCard(padding: 28) {
                            VStack(spacing: 8) {
                                Image(systemName: "text.badge.checkmark")
                                    .font(.title)
                                    .foregroundStyle(.secondary)
                                Text(activeTagFilter != nil
                                    ? "No \(activeTagFilter!.name) items in this report."
                                    : (activeFilter == .all
                                        ? "No supported updates for this period."
                                        : "No \(activeFilter.title.lowercased()) items in this report."))
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        ForEach(ReportContent.Status.allCases, id: \.self) { status in
                            let matching = visibleItems.filter { $0.status == status && $0.responsibility.isPersonalWork }
                            if !matching.isEmpty {
                                statusGroup(status, items: matching, rules: rules, auditConfig: auditConfig, showCategoryPill: activeTagFilter == nil)
                            }
                        }

                        let background = visibleItems.filter { !$0.responsibility.isPersonalWork }
                        if !background.isEmpty {
                            backgroundGroup(items: background, rules: rules, auditConfig: auditConfig, showCategoryPill: activeTagFilter == nil)
                        }
                    }

                    if activeTagFilter == nil && activeFilter == .all, let nextSteps = content.nextSteps, !nextSteps.isEmpty {
                        SurfaceCard(padding: 18) {
                            VStack(alignment: .leading, spacing: 10) {
                                HStack(spacing: 6) {
                                    Image(systemName: "checklist")
                                        .foregroundStyle(.purple)
                                    Text("Next Steps & Follow-ups")
                                        .font(.headline)
                                }
                                ForEach(Array(nextSteps.enumerated()), id: \.offset) { _, step in
                                    HStack(alignment: .top, spacing: 8) {
                                        Image(systemName: "arrow.turn.down.right")
                                            .font(.caption)
                                            .foregroundStyle(.purple.opacity(0.8))
                                            .padding(.top, 3)
                                        Text(verbatim: step)
                                            .font(.callout)
                                            .lineSpacing(3)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(22)
                .frame(maxWidth: 900, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        } else {
            let isGenerating = model.generating && model.generatingPeriodID == report.period.id
            VStack(spacing: 14) {
                if isGenerating {
                    ProgressView()
                        .controlSize(.large)
                    Text("Generating \(report.period.label)…")
                        .font(.headline)
                    Text("\(model.activeProviderLabel) is synthesizing your local timeline. This may take 30 seconds to a few minutes for full-day summaries.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)
                } else {
                    ContentUnavailableView(
                        report.state == .failed ? "Report Needs Retry" : "Report Queued",
                        systemImage: report.state == .failed ? "exclamationmark.triangle" : "hourglass",
                        description: Text(model.statusMessage ??
                            "Reports generate automatically once earlier dependent summaries are ready.")
                    )
                    if model.codexEnabled && model.isProviderReady {
                        Button {
                            if report.period.isManual {
                                model.regenerateReport(report)
                            } else {
                                model.retryReports()
                            }
                        } label: {
                            Label(report.state == .failed ? "Retry Now" : "Generate Now", systemImage: "sparkles")
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.generating)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private func budgetTruncationBanner(_ stats: ReportContent.BudgetStats) -> some View {
        let budgetKB = max(1, stats.budgetBytes / 1024)
        let usedKB = max(1, (stats.usedBytes + 512) / 1024)
        let totalKB = max(1, (stats.totalCandidateBytes + 512) / 1024)
        let totalCount = stats.includedCount + stats.omittedCount
        let dedupNote = stats.deduplicatedOCRCount > 0
            ? ", after deduplicating \(stats.deduplicatedOCRCount) overlapping screen captures"
            : ""
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                Text("Evidence exceeded the \(budgetKB) KB budget — some information may be missing")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Included \(stats.includedCount) of \(totalCount) records (\(usedKB) KB sent out of \(totalKB) KB total; \(stats.omittedCount) lower-priority records omitted\(dedupNote)).")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.42), lineWidth: 1)
        )
    }

    private func timeSnapshotStrip(_ snap: ReportContent.TimeSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 16) {
                Label(DurationFormatter.compact(snap.activeSeconds) + " active", systemImage: "clock.fill")
                    .font(.callout.weight(.semibold).monospacedDigit())
                    .foregroundStyle(EventKind.activity.tint)

                if let s = snap.activeStart, let e = snap.activeEnd {
                    Text("\(s.formatted(date: .omitted, time: .shortened)) – \(e.formatted(date: .omitted, time: .shortened))")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if let tags = snap.tagBreakdown, !tags.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    GeometryReader { geo in
                        HStack(spacing: 2) {
                            ForEach(tags) { slice in
                                let frac = max(0.015, slice.seconds / max(1, snap.activeSeconds))
                                RoundedRectangle(cornerRadius: 3, style: .continuous)
                                    .fill(slice.color.gradient)
                                    .frame(width: max(5, (geo.size.width - CGFloat(max(0, tags.count - 1) * 2)) * frac))
                                    .help("\(slice.tagName): \(DurationFormatter.compact(slice.seconds))")
                            }
                        }
                    }
                    .frame(height: 7)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(tags.prefix(8)) { slice in
                                let pct = snap.activeSeconds > 0 ? Int((slice.seconds / snap.activeSeconds * 100).rounded()) : 0
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(slice.color)
                                        .frame(width: 7, height: 7)
                                    Text(slice.tagName)
                                        .font(.caption.weight(.medium))
                                    Text("\(DurationFormatter.compact(slice.seconds)) · \(pct)%")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(slice.color.opacity(0.09), in: Capsule())
                            }
                        }
                    }
                }
            }

            if !snap.topApps.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(snap.topApps.prefix(6)) { app in
                            HStack(spacing: 6) {
                                AppIconView(bundleID: app.bundleID, appName: app.appName, size: 16)
                                Text(app.appName)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Text(DurationFormatter.compact(app.seconds))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(0.045), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private func categoryFilterBar(total: Int, work: Int, personal: Int, tagCounts: [(tag: ActivityTag, count: Int)]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(ReportCategoryFilter.allCases) { option in
                    let count: Int = switch option {
                    case .all: total
                    case .work: work
                    case .personal: personal
                    }
                    let isSelected = selectedTagFilterID == nil && categoryFilter == option
                    Button {
                        selectedTagFilterID = nil
                        categoryFilter = option
                    } label: {
                        HStack(spacing: 5) {
                            if option == .work {
                                Image(systemName: ReportContent.Category.work.icon)
                                    .font(.caption2)
                            } else if option == .personal {
                                Image(systemName: ReportContent.Category.personal.icon)
                                    .font(.caption2)
                            }
                            Text(option.title)
                                .font(.callout.weight(isSelected ? .semibold : .medium))
                            Text("\(count)")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(isSelected ? .white.opacity(0.9) : .secondary)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    isSelected ? Color.white.opacity(0.22) : Color.primary.opacity(0.07),
                                    in: Capsule()
                                )
                        }
                        .foregroundStyle(isSelected ? .white : .primary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5)
                        .background(
                            isSelected ? Color.accentColor : Color(nsColor: .controlBackgroundColor),
                            in: Capsule()
                        )
                        .overlay(
                            Capsule()
                                .strokeBorder(isSelected ? Color.clear : Color.primary.opacity(0.1), lineWidth: 1)
                        )
                    }
                    .buttonStyle(.plain)
                }

                if !tagCounts.isEmpty {
                    Divider().frame(height: 16)
                    ForEach(tagCounts, id: \.tag.id) { entry in
                        let isSelected = selectedTagFilterID == entry.tag.id
                        Button {
                            selectedTagFilterID = isSelected ? nil : entry.tag.id
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(isSelected ? Color.white : entry.tag.color)
                                    .frame(width: 7, height: 7)
                                Text(entry.tag.name)
                                    .font(.callout.weight(isSelected ? .semibold : .medium))
                                Text("\(entry.count)")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(isSelected ? .white.opacity(0.9) : .secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        isSelected ? Color.white.opacity(0.22) : Color.primary.opacity(0.07),
                                        in: Capsule()
                                    )
                            }
                            .foregroundStyle(isSelected ? .white : .primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                isSelected ? entry.tag.color : Color(nsColor: .controlBackgroundColor),
                                in: Capsule()
                            )
                            .overlay(
                                Capsule()
                                    .strokeBorder(isSelected ? Color.clear : entry.tag.color.opacity(0.3), lineWidth: 1)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func statusGroup(_ status: ReportContent.Status, items: [ReportContent.Item],
                             rules: ProjectCategoryRules, auditConfig: TimeAuditConfig, showCategoryPill: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: status.icon)
                    .foregroundStyle(status.tint)
                Text(status.title)
                    .font(.headline)
                Text("\(items.count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .padding(.top, 4)

            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                reportItemCard(item, accentTint: status.tint, showStatusPill: true,
                               rules: rules, auditConfig: auditConfig, showCategoryPill: showCategoryPill)
            }
        }
    }

    private func backgroundGroup(items: [ReportContent.Item], rules: ProjectCategoryRules,
                                 auditConfig: TimeAuditConfig, showCategoryPill: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "eye")
                    .foregroundStyle(.secondary)
                Text("Background & Observed")
                    .font(.headline)
                    .foregroundStyle(.secondary)
                Text("\(items.count)")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .padding(.top, 4)

            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                reportItemCard(item, accentTint: .secondary, showStatusPill: false,
                               rules: rules, auditConfig: auditConfig, showCategoryPill: showCategoryPill)
            }
        }
    }

    private func reportItemCard(_ item: ReportContent.Item, accentTint: Color, showStatusPill: Bool,
                                rules: ProjectCategoryRules, auditConfig: TimeAuditConfig, showCategoryPill: Bool) -> some View {
        let matchedTag = item.effectiveTag(using: auditConfig, legacyRules: rules)
        let effectiveCategory = item.effectiveCategory(using: rules, auditConfig: auditConfig)
        return SurfaceCard(padding: 16, cornerRadius: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: item.project)
                        .font(.headline)
                        .foregroundStyle(item.responsibility.isPersonalWork ? .primary : .secondary)
                    Spacer(minLength: 8)
                    if showStatusPill {
                        StatusPill(text: item.status.title, icon: item.status.icon, tint: item.status.tint)
                    }
                }

                HStack(spacing: 6) {
                    StatusPill(
                        text: item.attributionLabel,
                        icon: item.responsibility.icon,
                        tint: item.responsibility.tint
                    )
                    if showCategoryPill {
                        if let tag = matchedTag {
                            StatusPill(
                                text: tag.name,
                                icon: tag.icon,
                                tint: tag.color
                            )
                        } else if effectiveCategory != .other {
                            StatusPill(
                                text: effectiveCategory.title,
                                icon: effectiveCategory.icon,
                                tint: effectiveCategory.tint
                            )
                        }
                    }
                    if let hint = item.timeHint, !hint.isEmpty {
                        Text(verbatim: hint)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.055), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }

                Text(verbatim: item.update)
                    .font(.body)
                    .foregroundStyle(item.responsibility.isPersonalWork ? .primary : .secondary)
                    .lineSpacing(3.5)
                    .textSelection(.enabled)

                if let details = item.details, !details.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(details.enumerated()), id: \.offset) { _, bullet in
                            HStack(alignment: .top, spacing: 8) {
                                Circle()
                                    .fill(accentTint.opacity(0.75))
                                    .frame(width: 5, height: 5)
                                    .padding(.top, 6)
                                Text(verbatim: bullet)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(2.5)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(.top, 2)
                }

                let sources = model.evidence(item.evidenceIDs)
                if !sources.isEmpty {
                    Divider()
                    FlowEvidenceChips(sources: sources) { selectedSource in
                        evidence = selectedSource
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct FlowEvidenceChips: View {
    let sources: [JournalEvent]
    let onSelect: (JournalEvent) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(sources) { source in
                    Button {
                        onSelect(source)
                    } label: {
                        HStack(spacing: 6) {
                            if let change = source.fileChange {
                                FileIconView(path: change.path, isBatch: change.action == .batch, size: 15)
                            } else {
                                AppIconView(bundleID: source.bundleID, appName: source.appName, size: 15)
                            }
                            Text(verbatim: source.fileChange?.name ?? source.appName)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Text(source.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct MarkdownDocument: FileDocument {
    static let contentType = UTType(filenameExtension: "md") ?? .plainText
    static let readableContentTypes = [contentType]
    var text: String

    init(text: String = "") { self.text = text }
    init(configuration: ReadConfiguration) throws {
        text = String(decoding: configuration.file.regularFileContents ?? Data(), as: UTF8.self)
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: Data(text.utf8))
    }
}
