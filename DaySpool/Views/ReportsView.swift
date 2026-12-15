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
                                if model.codexEnabled {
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
                    .frame(minWidth: 220, idealWidth: 265, maxWidth: 320)

                    if let selected {
                        reportDetail(selected)
                            .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView(
                            "Select a Report",
                            systemImage: "doc.text.magnifyingglass",
                            description: Text("Pick a generated summary to read its updates and inspect source records.")
                        )
                        .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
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
                    Text("Generating with Codex…")
                        .font(.callout.weight(.medium))
                }
            } else if model.codexEnabled {
                StatusPill(
                    text: model.codexExecutable != nil ? "Codex CLI Connected" : "Codex CLI Missing",
                    icon: model.codexExecutable != nil ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                    tint: model.codexExecutable != nil ? .green : .orange
                )
            } else {
                StatusPill(text: "Codex Reports Disabled", icon: "sparkles", tint: .secondary)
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
                    .disabled(model.generating)
                }

                Button {
                    model.generateLastHour()
                } label: {
                    Label("Generate Last Hour", systemImage: "sparkles")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(model.generating)
            } else {
                SettingsLink {
                    Label("Enable Codex in Settings", systemImage: "gearshape")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Empty State

    private var emptyReportsState: some View {
        VStack(spacing: 16) {
            ContentUnavailableView(
                "No \(kind.title) Reports Yet",
                systemImage: "sparkles.rectangle.stack",
                description: Text(model.codexEnabled
                    ? "Reports are queued automatically when a period with recorded activity ends, or you can generate the last hour right now."
                    : "Turn on Codex CLI in Settings to automatically summarize your recorded timeline into traceable reports.")
            )
            if model.codexEnabled {
                HStack(spacing: 10) {
                    Button {
                        model.generateLastHour()
                    } label: {
                        Label("Generate Last Hour Now", systemImage: "sparkles")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.generating)
                }
            } else {
                SettingsLink {
                    Label("Open Report Settings", systemImage: "gearshape")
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
        return VStack(alignment: .leading, spacing: 6) {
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
                        Label(count == 0 ? "No updates" : "\(count) \(count == 1 ? "update" : "updates")",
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
            }
        }
        .padding(.vertical, 5)
    }

    // MARK: - Report Detail

    @ViewBuilder
    private func reportDetail(_ report: StoredReport) -> some View {
        if let content = report.content {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Header Card
                    SurfaceCard(padding: 18) {
                        HStack(alignment: .top, spacing: 14) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 8) {
                                    StatusPill(text: "\(report.period.kind.title) Summary", icon: "sparkles", tint: .accentColor)
                                    if report.period.isManual {
                                        StatusPill(text: "Manual Run", icon: "hand.tap", tint: .secondary)
                                    }
                                }
                                Text(report.period.label)
                                    .font(.title2.weight(.semibold))
                                Text("\(content.items.count) \(content.items.count == 1 ? "update" : "updates") grounded in recorded evidence")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            HStack(spacing: 8) {
                                CopyButton(text: content.markdown(for: report.period), label: "Copy Markdown")
                                Button {
                                    document = MarkdownDocument(text: content.markdown(for: report.period))
                                    fileName = "DaySpool-\(report.period.kind.rawValue)-\(Int(report.period.start.timeIntervalSince1970))"
                                    showingExport = true
                                } label: {
                                    Label("Export…", systemImage: "square.and.arrow.up")
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)

                                if model.codexEnabled {
                                    Button {
                                        model.regenerateReport(report)
                                    } label: {
                                        Image(systemName: "arrow.clockwise")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .disabled(model.generating)
                                    .help("Regenerate report")
                                }
                            }
                        }
                    }

                    if content.items.isEmpty {
                        SurfaceCard(padding: 28) {
                            VStack(spacing: 8) {
                                Image(systemName: "text.badge.checkmark")
                                    .font(.title)
                                    .foregroundStyle(.secondary)
                                Text("No supported updates for this period.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    } else {
                        ForEach(ReportContent.Status.allCases, id: \.self) { status in
                            let matching = content.items.filter { $0.status == status }
                            if !matching.isEmpty {
                                statusGroup(status, items: matching)
                            }
                        }
                    }
                }
                .padding(22)
                .frame(maxWidth: 880, alignment: .leading)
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
                    Text("Codex CLI is summarizing your local evidence. This usually takes 10–30 seconds.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 360)
                } else {
                    ContentUnavailableView(
                        report.state == .failed ? "Report Needs Retry" : "Report Queued",
                        systemImage: report.state == .failed ? "exclamationmark.triangle" : "hourglass",
                        description: Text(model.statusMessage ??
                            "Reports generate automatically once earlier dependent summaries are ready.")
                    )
                    if model.codexEnabled {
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

    private func statusGroup(_ status: ReportContent.Status, items: [ReportContent.Item]) -> some View {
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
                SurfaceCard(padding: 16, cornerRadius: 12) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(verbatim: item.project)
                                .font(.headline)
                            Spacer()
                            StatusPill(text: status.title, icon: status.icon, tint: status.tint)
                        }

                        Text(verbatim: item.update)
                            .font(.body)
                            .lineSpacing(3)
                            .textSelection(.enabled)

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
