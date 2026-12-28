import SwiftUI
import UniformTypeIdentifiers

struct ReportsView: View {
    let model: DaySpoolModel
    let kind: ReportKind
    @Binding var selectedID: String?
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingExport = false
    @State private var document = MarkdownDocument()
    @State private var fileName = "DaySpool"
    @State private var exportError: String?
    @State private var evidence: JournalEvent?
    @State private var categoryFilter: ReportCategoryFilter = .all
    @State private var selectedTagFilterID: String? = nil
    @State private var showDetailEntrance = false
    @Namespace private var filterNamespace

    private var reports: [StoredReport] {
        model.reportList.filter { $0.period.kind == kind }
    }

    private var failedCount: Int {
        model.reportList.filter { $0.state == .failed }.count
    }

    var body: some View {
        let selected = reports.first { $0.id == selectedID } ?? reports.first
        VStack(spacing: 0) {
            actionHeader
            Rectangle()
                .fill(DaySpoolPalette.hairline(for: colorScheme))
                .frame(height: 0.75)

            if let message = model.statusMessage {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                    Text(message)
                        .font(.dayspool(size: 12.5))
                        .lineLimit(2)
                    Spacer()
                    Button("Dismiss") {
                        withAnimation(DaySpoolMotion.toastExit) {
                            model.dismissStatusMessage()
                        }
                    }
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.mini)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
                .background(DaySpoolPalette.warmAmber.opacity(colorScheme == .dark ? 0.14 : 0.08))

                Rectangle()
                    .fill(DaySpoolPalette.hairline(for: colorScheme))
                    .frame(height: 0.75)
            }

            if reports.isEmpty {
                emptyReportsState
            } else {
                HSplitView {
                    reportListPane(selectedReportID: selected?.id)
                        .frame(minWidth: 250, idealWidth: 295, maxWidth: 350)

                    if let selected {
                        reportDetail(selected)
                            .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        VStack(spacing: 12) {
                            DaySpoolIconTile(systemImage: "doc.text.magnifyingglass", size: .large)
                            Text("Select a Report")
                                .font(.dayspool(size: 15, weight: .semibold))
                            Text("Pick a generated summary to read its overview, key workstreams, and source records.")
                                .font(.dayspool(size: 12.5))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 300)
                        }
                        .frame(minWidth: 400, maxWidth: .infinity, maxHeight: .infinity)
                        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
                    }
                }
            }
        }
        .background(DaySpoolPalette.canvasBackground(for: colorScheme).ignoresSafeArea())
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
                    DaySpoolIconTile(systemImage: event.kind.icon, size: .compact)
                    Text("Source Record")
                        .font(.dayspool(size: 15, weight: .semibold))
                    Spacer()
                    Button("Done") { evidence = nil }
                        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                        .controlSize(.small)
                        .keyboardShortcut(.cancelAction)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                Rectangle()
                    .fill(DaySpoolPalette.hairline(for: colorScheme))
                    .frame(height: 0.75)
                EventDetailView(event: event, model: model)
            }
            .frame(width: 600, height: 460)
            .background(DaySpoolPalette.canvasBackground(for: colorScheme))
            .dayspoolAppTypography()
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
        let remoteHost = model.remoteSummaryHostPeer
        return HStack(spacing: 12) {
            if model.generating {
                HStack(spacing: 7) {
                    ProgressView().controlSize(.small)
                    Text("Generating with \(model.activeProviderLabel)…")
                        .font(.dayspool(size: 12.5, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
                .overlay {
                    DaySpoolShimmerSweep().clipShape(Capsule())
                }
            } else {
                Menu {
                    if model.isMultiDeviceSyncActive {
                        Section("Auto-Summary Host (Synced)") {
                            Button {
                                model.setSummaryHost(deviceID: nil)
                            } label: {
                                HStack {
                                    Text("Off (Manual Only)")
                                    if model.summaryHostDeviceID == nil { Image(systemName: "checkmark") }
                                }
                            }
                            ForEach(model.syncPeers.filter(\.keyMatches)) { peer in
                                Button {
                                    model.setSummaryHost(deviceID: peer.deviceID)
                                } label: {
                                    HStack {
                                        Text(peer.isCurrentDevice ? "\(peer.deviceName) (This Mac)" : peer.deviceName)
                                        if model.summaryHostDeviceID == peer.deviceID { Image(systemName: "checkmark") }
                                    }
                                }
                            }
                        }
                        Divider()
                    }
                    Section("This Mac’s AI Engine") {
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
                    }
                } label: {
                    HStack(spacing: 6) {
                        if let remoteHost {
                            Circle()
                                .fill(DaySpoolPalette.recordingEmerald)
                                .frame(width: 6.5, height: 6.5)
                            Text("Auto on \(remoteHost.deviceName)")
                                .font(.dayspool(size: 12, weight: .medium))
                        } else if model.codexEnabled {
                            Circle()
                                .fill(model.isProviderReady ? DaySpoolPalette.recordingEmerald : DaySpoolPalette.warmAmber)
                                .frame(width: 6.5, height: 6.5)
                            Text(model.isProviderReady ? "Auto · \(model.activeProviderLabel)" : "\(model.reportProviderKind.shortTitle) Needs Setup")
                                .font(.dayspool(size: 12, weight: .medium))
                        } else {
                            Image(systemName: model.isProviderReady ? "sparkles" : "exclamationmark.triangle.fill")
                                .font(.dayspool(size: 10.5))
                                .foregroundStyle(model.isProviderReady ? .secondary : DaySpoolPalette.warningInk(for: colorScheme))
                            Text(model.isProviderReady ? "Manual · \(model.activeProviderLabel)" : "AI Setup Needed")
                                .font(.dayspool(size: 12, weight: .medium))
                        }
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.dayspool(size: 9, weight: .semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .foregroundStyle(.primary.opacity(0.88))
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                    }
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Switch automatic summary host or this Mac’s AI engine")
            }

            Spacer()

            if model.isProviderReady {
                if model.codexEnabled && failedCount > 0 {
                    Button {
                        model.retryReports()
                    } label: {
                        Label("Retry Failed (\(failedCount))", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.small)
                    .disabled(model.generating)
                }

                primaryGenerateButton
            } else if remoteHost == nil {
                SettingsLink {
                    Label("Configure AI Provider", systemImage: "gearshape")
                }
                .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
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
            .buttonStyle(DaySpoolPrimaryPillButtonStyle())
            .controlSize(.small)
            .disabled(model.generating || !model.isProviderReady)
        case .week:
            Button {
                model.generateManualWeekReport(for: Date())
            } label: {
                Label("Summarize This Week", systemImage: "sparkles")
            }
            .buttonStyle(DaySpoolPrimaryPillButtonStyle())
            .controlSize(.small)
            .disabled(model.generating || !model.isProviderReady)
        }
    }

    // MARK: - Custom Monochrome Report List Pane

    private func reportListPane(selectedReportID: String?) -> some View {
        ScrollView {
            LazyVStack(spacing: 6) {
                ForEach(Array(reports.enumerated()), id: \.element.id) { index, report in
                    ReportListCard(
                        report: report,
                        isSelected: selectedReportID == report.id,
                        isGenerating: model.generating && model.generatingPeriodID == report.period.id
                    ) {
                        selectedID = report.id
                    }
                    .daySpoolListReveal(index: index)
                    .contextMenu {
                        if model.isProviderReady {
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
            }
            .padding(12)
        }
        .daySpoolListSettling(generation: kind)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
    }

    // MARK: - Empty State

    private var emptyReportsState: some View {
        let remoteHost = model.remoteSummaryHostPeer
        return VStack(spacing: 14) {
            DaySpoolIconTile(systemImage: "sparkles.rectangle.stack", size: .large)
            Text("No \(kind.title) Reports Yet")
                .font(.dayspool(size: 16, weight: .semibold))
                .tracking(-0.2)
            Text(remoteHost != nil
                ? "Reports are generated automatically on \(remoteHost!.deviceName) and synced here, or you can generate one right now on this Mac."
                : (model.codexEnabled
                    ? "Reports are queued automatically when a period with recorded activity ends, or you can generate one right now."
                    : "Generate a report on demand with this Mac’s AI engine, or choose an Auto-Summary Host in Settings."))
                .font(.dayspool(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)

            if model.isProviderReady {
                primaryGenerateButton
                    .padding(.top, 4)
            } else {
                SettingsLink {
                    Label("Open AI Report Settings", systemImage: "gearshape")
                }
                .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                .controlSize(.small)
                .padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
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
                    SurfaceCard(padding: 22, cornerRadius: DaySpoolRadius.panel, elevated: true) {
                        VStack(alignment: .leading, spacing: 15) {
                            HStack(alignment: .top, spacing: 14) {
                                VStack(alignment: .leading, spacing: 7) {
                                    HStack(spacing: 6) {
                                        StatusPill(text: "\(report.period.kind.title) Summary", icon: "sparkles", tone: .ink)
                                        if let provider = content.providerLabel, !provider.isEmpty {
                                            StatusPill(text: provider, tone: .neutral)
                                        }
                                        if report.period.isManual {
                                            StatusPill(text: "Manual", icon: "hand.tap", tone: .neutral)
                                        }
                                        if let stats = content.budgetStats {
                                            let budgetKB = max(1, stats.budgetBytes / 1024)
                                            let usedKB = max(1, (stats.usedBytes + 512) / 1024)
                                            if stats.wasTruncated {
                                                StatusPill(text: "Over \(budgetKB) KB Budget", icon: "exclamationmark.triangle.fill", tone: .warning)
                                            } else {
                                                StatusPill(text: "\(usedKB) / \(budgetKB) KB", icon: "checkmark.shield", tone: .neutral)
                                            }
                                        }
                                    }

                                    Text(report.period.label)
                                        .font(.dayspool(size: 22, weight: .bold))
                                        .tracking(-0.45)

                                    if let headline = content.headline, !headline.isEmpty {
                                        Text(verbatim: headline)
                                            .font(.dayspool(size: 14.5, weight: .semibold))
                                            .foregroundStyle(.primary.opacity(0.88))
                                            .textSelection(.enabled)
                                    }
                                }

                                Spacer(minLength: 8)

                                HStack(spacing: 7) {
                                    CopyButton(text: exportMarkdown, label: copyLabel)

                                    Button {
                                        document = MarkdownDocument(text: exportMarkdown)
                                        let suffix = activeTagFilter.map { "-\($0.id)" } ?? (activeFilter == .all ? "" : "-\(activeFilter.rawValue)")
                                        fileName = "DaySpool-\(report.period.kind.rawValue)\(suffix)-\(Int(report.period.start.timeIntervalSince1970))"
                                        showingExport = true
                                    } label: {
                                        Label("Export…", systemImage: "square.and.arrow.up")
                                    }
                                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                                    .controlSize(.small)

                                    if model.isProviderReady {
                                        Button {
                                            model.regenerateReport(report)
                                        } label: {
                                            Image(systemName: "arrow.clockwise")
                                        }
                                        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                                        .controlSize(.small)
                                        .disabled(model.generating)
                                        .help("Regenerate on this Mac with \(model.activeProviderLabel)")
                                    }
                                }
                            }

                            if let snap = content.timeSnapshot, snap.activeSeconds > 0 {
                                Rectangle()
                                    .fill(DaySpoolPalette.hairline(for: colorScheme))
                                    .frame(height: 0.75)
                                timeSnapshotStrip(snap)
                            }

                            if let overview = content.overview, !overview.isEmpty {
                                Rectangle()
                                    .fill(DaySpoolPalette.hairline(for: colorScheme))
                                    .frame(height: 0.75)
                                Text(verbatim: overview)
                                    .font(.dayspool(size: 13.5))
                                    .lineSpacing(5)
                                    .foregroundStyle(.primary.opacity(0.90))
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            } else if content.headline == nil && !content.items.isEmpty {
                                HStack(spacing: 8) {
                                    Text("\(content.items.count) \(content.items.count == 1 ? "update" : "updates") grounded in recorded evidence")
                                        .font(.dayspool(size: 12.5))
                                        .foregroundStyle(.secondary)
                                    if model.isProviderReady {
                                        Text("· Click ↻ to upgrade this summary")
                                            .font(.dayspool(size: 11.5))
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                            }
                        }
                    }
                    .staggeredCardEntrance(isShowing: showDetailEntrance, index: 0, baseOffset: 16, offsetIncrement: 14)

                    if let stats = content.budgetStats, stats.wasTruncated {
                        budgetTruncationBanner(stats)
                            .staggeredCardEntrance(isShowing: showDetailEntrance, index: 1, baseOffset: 16, offsetIncrement: 14)
                    }

                    if showCategoryBar {
                        categoryFilterBar(
                            total: content.items.count,
                            work: workCount,
                            personal: personalCount,
                            tagCounts: presentTagCounts
                        )
                        .staggeredCardEntrance(isShowing: showDetailEntrance, index: 1, baseOffset: 14, offsetIncrement: 10)
                    }

                    if visibleItems.isEmpty && (activeTagFilter != nil || activeFilter != .all || (content.overview ?? "").isEmpty) {
                        SurfaceCard(padding: 30) {
                            VStack(spacing: 8) {
                                DaySpoolIconTile(systemImage: "text.badge.checkmark", size: .regular)
                                Text(activeTagFilter != nil
                                    ? "No \(activeTagFilter!.name) items in this report."
                                    : (activeFilter == .all
                                        ? "No supported updates for this period."
                                        : "No \(activeFilter.title.lowercased()) items in this report."))
                                    .font(.dayspool(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        ForEach(Array(ReportContent.Status.allCases.enumerated()), id: \.element) { idx, status in
                            let matching = visibleItems.filter { $0.status == status && $0.responsibility.isPersonalWork }
                            if !matching.isEmpty {
                                statusGroup(status, items: matching, rules: rules, auditConfig: auditConfig, showCategoryPill: activeTagFilter == nil)
                                    .staggeredCardEntrance(isShowing: showDetailEntrance, index: idx + 2, baseOffset: 16, offsetIncrement: 12)
                            }
                        }

                        let background = visibleItems.filter { !$0.responsibility.isPersonalWork }
                        if !background.isEmpty {
                            backgroundGroup(items: background, rules: rules, auditConfig: auditConfig, showCategoryPill: activeTagFilter == nil)
                                .staggeredCardEntrance(isShowing: showDetailEntrance, index: 5, baseOffset: 16, offsetIncrement: 12)
                        }
                    }

                    if activeTagFilter == nil && activeFilter == .all, let nextSteps = content.nextSteps, !nextSteps.isEmpty {
                        SurfaceCard(padding: 20, cornerRadius: DaySpoolRadius.panel) {
                            VStack(alignment: .leading, spacing: 11) {
                                DaySpoolSectionHeader("Next Steps & Follow-ups", count: nextSteps.count)
                                ForEach(Array(nextSteps.enumerated()), id: \.offset) { _, step in
                                    HStack(alignment: .top, spacing: 9) {
                                        Image(systemName: "arrow.turn.down.right")
                                            .font(.dayspool(size: 11, weight: .semibold))
                                            .foregroundStyle(.secondary)
                                            .padding(.top, 3)
                                        Text(verbatim: step)
                                            .font(.dayspool(size: 13))
                                            .lineSpacing(3.5)
                                            .textSelection(.enabled)
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .staggeredCardEntrance(isShowing: showDetailEntrance, index: 6, baseOffset: 16, offsetIncrement: 12)
                    }
                }
                .padding(24)
                .frame(maxWidth: 920, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
            }
            .background(DaySpoolPalette.canvasBackground(for: colorScheme))
            .id(report.id)
            .task(id: report.id) {
                var tx = Transaction(animation: nil)
                tx.disablesAnimations = true
                withTransaction(tx) { showDetailEntrance = false }
                try? await Task.sleep(for: .milliseconds(25))
                guard !Task.isCancelled else { return }
                showDetailEntrance = true
            }
        } else {
            let isGenerating = model.generating && model.generatingPeriodID == report.period.id
            VStack(spacing: 16) {
                if isGenerating {
                    SurfaceCard(padding: 28, cornerRadius: DaySpoolRadius.panel) {
                        VStack(spacing: 12) {
                            ProgressView().controlSize(.regular)
                            Text("Generating \(report.period.label)…")
                                .font(.dayspool(size: 16, weight: .semibold))
                            Text("\(model.activeProviderLabel) is synthesizing your local timeline. This may take 30 seconds to a few minutes for full-day summaries.")
                                .font(.dayspool(size: 12.5))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .frame(maxWidth: 360)
                        }
                        .frame(maxWidth: 420)
                    }
                    .overlay {
                        DaySpoolShimmerSweep()
                            .clipShape(RoundedRectangle(cornerRadius: DaySpoolRadius.panel, style: .continuous))
                    }
                } else {
                    DaySpoolIconTile(
                        systemImage: report.state == .failed ? "exclamationmark.triangle" : "hourglass",
                        tint: report.state == .failed ? DaySpoolPalette.warmAmber : nil,
                        size: .large,
                        usesSemanticTint: report.state == .failed
                    )
                    Text(report.state == .failed ? "Report Needs Retry" : "Report Queued")
                        .font(.dayspool(size: 16, weight: .semibold))
                    Text(model.statusMessage ?? "Reports generate automatically once earlier dependent summaries are ready.")
                        .font(.dayspool(size: 12.5))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)

                    if model.isProviderReady {
                        Button {
                            if report.period.isManual || !model.codexEnabled {
                                model.regenerateReport(report)
                            } else {
                                model.retryReports()
                            }
                        } label: {
                            Label(report.state == .failed ? "Retry Now" : "Generate Now", systemImage: "sparkles")
                        }
                        .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                        .controlSize(.regular)
                        .disabled(model.generating)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(DaySpoolPalette.canvasBackground(for: colorScheme))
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
            DaySpoolIconTile(systemImage: "exclamationmark.triangle.fill", tint: DaySpoolPalette.warmAmber, size: .compact, usesSemanticTint: true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Evidence exceeded the \(budgetKB) KB budget — some information may be missing")
                    .font(.dayspool(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                Text("Included \(stats.includedCount) of \(totalCount) records (\(usedKB) KB sent out of \(totalKB) KB total; \(stats.omittedCount) lower-priority records omitted\(dedupNote)).")
                    .font(.dayspool(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(DaySpoolPalette.warmAmber.opacity(colorScheme == .dark ? 0.13 : 0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(DaySpoolPalette.warmAmber.opacity(0.32), lineWidth: DaySpoolRadius.hairline)
        }
    }

    private func timeSnapshotStrip(_ snap: ReportContent.TimeSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 14) {
                Label(DurationFormatter.compact(snap.activeSeconds) + " active", systemImage: "clock")
                    .font(.dayspool(size: 13, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)

                if let s = snap.activeStart, let e = snap.activeEnd {
                    Text("\(s.formatted(date: .omitted, time: .shortened)) – \(e.formatted(date: .omitted, time: .shortened))")
                        .font(.dayspool(size: 12.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }

            if let tags = snap.tagBreakdown, !tags.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    GeometryReader { geo in
                        let gap = CGFloat(max(0, tags.count - 1) * 3)
                        let usable = max(1, geo.size.width - gap)
                        HStack(spacing: 3) {
                            ForEach(tags) { slice in
                                let frac = max(0.015, slice.seconds / max(1, snap.activeSeconds))
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(slice.color.opacity(0.86))
                                    .frame(width: max(5, usable * frac))
                                    .help("\(slice.tagName): \(DurationFormatter.compact(slice.seconds))")
                            }
                        }
                    }
                    .frame(height: 7)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(tags.prefix(8)) { slice in
                                let pct = snap.activeSeconds > 0 ? Int((slice.seconds / snap.activeSeconds * 100).rounded()) : 0
                                HStack(spacing: 5) {
                                    Circle()
                                        .fill(slice.color)
                                        .frame(width: 6.5, height: 6.5)
                                    Text(slice.tagName)
                                        .font(.dayspool(size: 11.5, weight: .medium))
                                    Text("\(DurationFormatter.compact(slice.seconds)) · \(pct)%")
                                        .font(.dayspool(size: 11))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                                }
                            }
                        }
                    }
                }
            }

            if !snap.topApps.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(snap.topApps.prefix(6)) { app in
                            HStack(spacing: 6) {
                                AppIconView(bundleID: app.bundleID, appName: app.appName, size: 15)
                                Text(app.appName)
                                    .font(.dayspool(size: 11.5, weight: .medium))
                                    .lineLimit(1)
                                Text(DurationFormatter.compact(app.seconds))
                                    .font(.dayspool(size: 11))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
                        }
                    }
                }
            }
        }
    }

    private func categoryFilterBar(total: Int, work: Int, personal: Int, tagCounts: [(tag: ActivityTag, count: Int)]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(ReportCategoryFilter.allCases) { option in
                    let count: Int = switch option {
                    case .all: total
                    case .work: work
                    case .personal: personal
                    }
                    let isSelected = selectedTagFilterID == nil && categoryFilter == option
                    Button {
                        withAnimation(DaySpoolMotion.segmented) {
                            selectedTagFilterID = nil
                            categoryFilter = option
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(option.title)
                                .font(.dayspool(size: 12, weight: isSelected ? .semibold : .medium))
                            Text("\(count)")
                                .font(.dayspool(size: 10.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? DaySpoolPalette.primaryInkInverse(for: colorScheme).opacity(0.8) : .secondary)
                        }
                        .foregroundStyle(isSelected ? DaySpoolPalette.primaryInkInverse(for: colorScheme) : .primary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(DaySpoolPalette.primaryInk(for: colorScheme))
                                    .matchedGeometryEffect(id: "reportFilter", in: filterNamespace)
                            } else {
                                Capsule()
                                    .fill(DaySpoolPalette.surfaceBackground(for: colorScheme))
                                    .overlay {
                                        Capsule().strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                                    }
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }

                if !tagCounts.isEmpty {
                    Rectangle()
                        .fill(DaySpoolPalette.hairline(for: colorScheme))
                        .frame(width: 0.75, height: 16)
                        .padding(.horizontal, 2)

                    ForEach(tagCounts, id: \.tag.id) { entry in
                        let isSelected = selectedTagFilterID == entry.tag.id
                        Button {
                            withAnimation(DaySpoolMotion.segmented) {
                                selectedTagFilterID = isSelected ? nil : entry.tag.id
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(isSelected ? DaySpoolPalette.primaryInkInverse(for: colorScheme) : entry.tag.color)
                                    .frame(width: 6.5, height: 6.5)
                                Text(entry.tag.name)
                                    .font(.dayspool(size: 12, weight: isSelected ? .semibold : .medium))
                                Text("\(entry.count)")
                                    .font(.dayspool(size: 10.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(isSelected ? DaySpoolPalette.primaryInkInverse(for: colorScheme).opacity(0.8) : .secondary)
                            }
                            .foregroundStyle(isSelected ? DaySpoolPalette.primaryInkInverse(for: colorScheme) : .primary)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 6)
                            .background {
                                if isSelected {
                                    Capsule()
                                        .fill(DaySpoolPalette.primaryInk(for: colorScheme))
                                        .matchedGeometryEffect(id: "reportFilter", in: filterNamespace)
                                } else {
                                    Capsule()
                                        .fill(DaySpoolPalette.surfaceBackground(for: colorScheme))
                                        .overlay {
                                            Capsule().strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                                        }
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }

    private func statusGroup(_ status: ReportContent.Status, items: [ReportContent.Item],
                             rules: ProjectCategoryRules, auditConfig: TimeAuditConfig, showCategoryPill: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DaySpoolSectionHeader(status.title, count: items.count)
                .padding(.top, 4)

            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                reportItemCard(item, showStatusPill: status == .blocked,
                               rules: rules, auditConfig: auditConfig, showCategoryPill: showCategoryPill)
            }
        }
    }

    private func backgroundGroup(items: [ReportContent.Item], rules: ProjectCategoryRules,
                                 auditConfig: TimeAuditConfig, showCategoryPill: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            DaySpoolSectionHeader("Background & Observed", count: items.count)
                .padding(.top, 4)

            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                reportItemCard(item, showStatusPill: false,
                               rules: rules, auditConfig: auditConfig, showCategoryPill: showCategoryPill)
            }
        }
    }

    private func reportItemCard(_ item: ReportContent.Item, showStatusPill: Bool,
                                rules: ProjectCategoryRules, auditConfig: TimeAuditConfig, showCategoryPill: Bool) -> some View {
        let matchedTag = item.effectiveTag(using: auditConfig, legacyRules: rules)
        let effectiveCategory = item.effectiveCategory(using: rules, auditConfig: auditConfig)
        return SurfaceCard(padding: 18, cornerRadius: DaySpoolRadius.card) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(verbatim: item.project)
                        .font(.dayspool(size: 15, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(item.responsibility.isPersonalWork ? .primary : .secondary)
                    Spacer(minLength: 8)
                    if showStatusPill {
                        StatusPill(text: item.status.title, icon: item.status.icon, tone: .warning)
                    } else if let hint = item.timeHint, !hint.isEmpty {
                        Text(verbatim: hint)
                            .font(.dayspool(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(spacing: 6) {
                    StatusPill(text: item.attributionLabel, icon: item.responsibility.icon, tone: .neutral)
                    if showCategoryPill {
                        if let tag = matchedTag {
                            StatusPill(text: tag.name, tone: .dot(tag.color))
                        } else if effectiveCategory != .other {
                            StatusPill(text: effectiveCategory.title, icon: effectiveCategory.icon, tone: .neutral)
                        }
                    }
                    if showStatusPill, let hint = item.timeHint, !hint.isEmpty {
                        StatusPill(text: hint, tone: .neutral)
                    }
                    Spacer(minLength: 0)
                }

                Text(verbatim: item.update)
                    .font(.dayspool(size: 13.5))
                    .foregroundStyle(item.responsibility.isPersonalWork ? Color.primary.opacity(0.92) : Color.secondary)
                    .lineSpacing(4)
                    .textSelection(.enabled)

                if let details = item.details, !details.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(details.enumerated()), id: \.offset) { _, bullet in
                            HStack(alignment: .top, spacing: 9) {
                                Circle()
                                    .fill(Color.primary.opacity(0.32))
                                    .frame(width: 4.5, height: 4.5)
                                    .padding(.top, 6.5)
                                Text(verbatim: bullet)
                                    .font(.dayspool(size: 12.5))
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(3)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                    .padding(.top, 2)
                }

                let sources = model.evidence(item.evidenceIDs)
                if !sources.isEmpty {
                    Rectangle()
                        .fill(DaySpoolPalette.hairline(for: colorScheme))
                        .frame(height: 0.75)
                    FlowEvidenceChips(sources: sources) { selectedSource in
                        evidence = selectedSource
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

// MARK: - Monochrome Report List Card

private struct ReportListCard: View {
    let report: StoredReport
    let isSelected: Bool
    let isGenerating: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(report.period.label)
                        .font(.dayspool(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if report.period.isManual {
                        Text("Manual")
                            .font(.dayspool(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
                    }
                }

                if let headline = report.content?.headline, !headline.isEmpty {
                    Text(verbatim: headline)
                        .font(.dayspool(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineSpacing(1.5)
                        .lineLimit(2)
                }

                HStack(spacing: 6) {
                    if isGenerating {
                        ProgressView().controlSize(.mini)
                        Text("Generating…")
                            .font(.dayspool(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                    } else {
                        switch report.state {
                        case .ready:
                            let count = report.content?.items.count ?? 0
                            Circle()
                                .fill(DaySpoolPalette.recordingEmerald)
                                .frame(width: 6, height: 6)
                            Text(count == 0 ? "No updates" : "\(count) \(count == 1 ? "workstream" : "workstreams")")
                                .font(.dayspool(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        case .pending:
                            Circle()
                                .fill(Color.secondary.opacity(0.45))
                                .frame(width: 6, height: 6)
                            Text("Queued")
                                .font(.dayspool(size: 11))
                                .foregroundStyle(.secondary)
                        case .failed:
                            Circle()
                                .fill(DaySpoolPalette.warmAmber)
                                .frame(width: 6, height: 6)
                            Text("Needs retry")
                                .font(.dayspool(size: 11, weight: .medium))
                                .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                        }
                    }

                    Spacer()

                    if let stats = report.content?.budgetStats, stats.wasTruncated {
                        Text("Over Budget")
                            .font(.dayspool(size: 10, weight: .semibold))
                            .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(DaySpoolPalette.warmAmber.opacity(0.14), in: Capsule())
                            .help("Evidence exceeded the \(max(1, stats.budgetBytes / 1024)) KB budget; \(stats.omittedCount) records omitted.")
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .daySpoolCardRim(isSelected: isSelected, isHovered: isHovered, cornerRadius: 12)
            .overlay {
                if isGenerating {
                    DaySpoolShimmerSweep()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct FlowEvidenceChips: View {
    let sources: [JournalEvent]
    let onSelect: (JournalEvent) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(sources) { source in
                    EvidenceChipButton(source: source) {
                        onSelect(source)
                    }
                }
            }
        }
    }
}

private struct EvidenceChipButton: View {
    let source: JournalEvent
    let action: () -> Void
    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let change = source.fileChange {
                    FileIconView(path: change.path, isBatch: change.action == .batch, size: 15)
                } else {
                    AppIconView(bundleID: source.bundleID, appName: source.appName, size: 15)
                }
                Text(verbatim: source.fileChange?.name ?? source.appName)
                    .font(.dayspool(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Text(source.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                    .font(.dayspool(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9.5)
            .padding(.vertical, 5)
            .background(
                isHovered ? DaySpoolPalette.subtleSurfaceStrong(for: colorScheme) : DaySpoolPalette.subtleSurface(for: colorScheme),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    isHovered ? DaySpoolPalette.hairlineStrong(for: colorScheme) : DaySpoolPalette.hairline(for: colorScheme),
                    lineWidth: DaySpoolRadius.hairline
                )
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DaySpoolMotion.hover) { isHovered = hovering }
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
