import AppKit
import SwiftUI

struct EventDetailView: View {
    let event: JournalEvent
    let model: DaySpoolModel
    var onDelete: (() -> Void)? = nil
    @Environment(\.colorScheme) private var colorScheme
    @State private var childEvents: [JournalEvent] = []
    @State private var loadingChildren = false
    @State private var showEntrance = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerCard
                    .staggeredCardEntrance(isShowing: showEntrance, index: 0, baseOffset: 14, offsetIncrement: 14, duration: 0.42, bounce: 0.18)

                metadataStrip
                    .staggeredCardEntrance(isShowing: showEntrance, index: 1, baseOffset: 14, offsetIncrement: 14, duration: 0.42, bounce: 0.18)

                if let change = event.fileChange {
                    fileDetailsCard(change)
                        .staggeredCardEntrance(isShowing: showEntrance, index: 2, baseOffset: 14, offsetIncrement: 14, duration: 0.42, bounce: 0.18)
                } else if let ocr = event.structuredOCR {
                    structuredOCRCard(ocr)
                        .staggeredCardEntrance(isShowing: showEntrance, index: 2, baseOffset: 14, offsetIncrement: 14, duration: 0.42, bounce: 0.18)
                } else if !event.body.isEmpty {
                    contentCard(
                        title: event.kind == .edit ? "Captured Text Edit" : "Recognized Screen Text",
                        text: event.body
                    )
                    .staggeredCardEntrance(isShowing: showEntrance, index: 2, baseOffset: 14, offsetIncrement: 14, duration: 0.42, bounce: 0.18)
                }

                if event.kind == .activity {
                    sessionContextSection
                }

                footerActions
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
        .task(id: event.id) {
            var tx = Transaction(animation: nil)
            tx.disablesAnimations = true
            withTransaction(tx) { showEntrance = false }
            Task {
                try? await Task.sleep(for: .milliseconds(25))
                guard !Task.isCancelled else { return }
                showEntrance = true
            }
            guard event.kind == .activity else {
                childEvents = []
                return
            }
            loadingChildren = true
            childEvents = await model.loadChildEvents(forSessionID: event.id)
            loadingChildren = false
        }
    }

    // MARK: - Header

    private var headerCard: some View {
        SurfaceCard(padding: 18, cornerRadius: DaySpoolRadius.panel) {
            HStack(alignment: .top, spacing: 14) {
                if let change = event.fileChange {
                    FileIconView(path: change.path, isBatch: change.action == .batch, size: 42)
                } else {
                    AppIconView(bundleID: event.bundleID, appName: event.appName, size: 42)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        StatusPill(text: event.kind.title, tone: .dot(event.kind.tint))
                        if let change = event.fileChange {
                            StatusPill(
                                text: change.action.shortLabel,
                                icon: change.action.icon,
                                tone: change.action == .removed ? .error : (change.action == .incomplete ? .warning : .neutral)
                            )
                        } else if event.kind == .activity {
                            StatusPill(text: DurationFormatter.detailed(event.duration), icon: "timer", tone: .ink)
                        }
                    }

                    Text(verbatim: event.fileChange?.name ?? event.appName)
                        .font(.dayspool(size: 19, weight: .bold))
                        .tracking(-0.3)
                        .textSelection(.enabled)

                    if !event.window.isEmpty {
                        Text(verbatim: event.window)
                            .font(.dayspool(size: 13))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .lineLimit(4)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var metadataStrip: some View {
        SurfaceCard(padding: 14, cornerRadius: 12) {
            HStack(spacing: 18) {
                metaColumn(label: "STARTED", value: event.start.formatted(date: .abbreviated, time: .standard), monospaced: true)

                if event.end > event.start {
                    dividerRule
                    metaColumn(label: "ENDED", value: event.end.formatted(date: .omitted, time: .standard), monospaced: true)
                }

                if let deviceName = event.deviceName, !deviceName.isEmpty {
                    dividerRule
                    metaColumn(label: "DEVICE", value: deviceName, monospaced: false)
                }

                if !event.bundleID.isEmpty && event.bundleID != "local.files" {
                    dividerRule
                    VStack(alignment: .leading, spacing: 2) {
                        Text("BUNDLE ID")
                            .font(.dayspool(size: 9.5, weight: .semibold))
                            .tracking(0.7)
                            .foregroundStyle(.tertiary)
                        Text(event.bundleID)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func metaColumn(label: String, value: String, monospaced: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.dayspool(size: 9.5, weight: .semibold))
                .tracking(0.7)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.dayspool(size: 12, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(monospaced ? .primary : .secondary)
                .lineLimit(1)
        }
    }

    private var dividerRule: some View {
        Rectangle()
            .fill(DaySpoolPalette.hairline(for: colorScheme))
            .frame(width: 0.75, height: 24)
    }

    // MARK: - File Details

    private func fileDetailsCard(_ change: FileChange) -> some View {
        SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                DaySpoolSectionHeader("File Details", subtitle: change.action.title)

                if let path = change.path {
                    VStack(alignment: .leading, spacing: 5) {
                        Text("PATH")
                            .font(.dayspool(size: 9.5, weight: .semibold))
                            .tracking(0.7)
                            .foregroundStyle(.tertiary)
                        Text(verbatim: path)
                            .font(.system(size: 12, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                DaySpoolPalette.subtleSurface(for: colorScheme),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                            }
                    }
                }

                if change.notifications > 1 {
                    Label("\(change.notifications) filesystem notifications merged", systemImage: "square.stack.3d.up")
                        .font(.dayspool(size: 12.5))
                        .foregroundStyle(.secondary)
                }

                if change.action == .incomplete {
                    Label("Some disk events were skipped during a heavy burst of filesystem activity.", systemImage: "exclamationmark.triangle")
                        .font(.dayspool(size: 12.5))
                        .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                }

                if let path = change.path {
                    HStack(spacing: 8) {
                        if FileManager.default.fileExists(atPath: path) {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                            } label: {
                                Label("Reveal in Finder", systemImage: "folder")
                            }
                            .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                            .controlSize(.small)
                        } else {
                            StatusPill(text: "File no longer on disk", icon: "questionmark.folder", tone: .neutral)
                        }
                        CopyButton(text: path, label: "Copy Path")
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Text / OCR Content Card

    private func structuredOCRCard(_ ocr: StructuredOCR) -> some View {
        let primary = ocr.primaryText
        return SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text("Recognized Screen Text")
                        .font(.dayspool(size: 14.5, weight: .semibold))
                    StatusPill(text: "Structured", tone: .neutral)
                    Spacer()
                    Text("\(primary.count) chars")
                        .font(.dayspool(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    CopyButton(text: primary)
                }
                Rectangle()
                    .fill(DaySpoolPalette.hairline(for: colorScheme))
                    .frame(height: 0.75)
                StructuredOCRBodyView(ocr: ocr, font: .dayspool(size: 13.5))
            }
        }
    }

    private func contentCard(title: String, text: String) -> some View {
        SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Text(title)
                        .font(.dayspool(size: 14.5, weight: .semibold))
                    Spacer()
                    Text("\(text.count) chars")
                        .font(.dayspool(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                    CopyButton(text: text)
                }
                Rectangle()
                    .fill(DaySpoolPalette.hairline(for: colorScheme))
                    .frame(height: 0.75)
                Text(verbatim: text)
                    .font(.dayspool(size: 13.5))
                    .textSelection(.enabled)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Attached Session Context

    @ViewBuilder
    private var sessionContextSection: some View {
        if loadingChildren {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading captured context for this session…")
                    .font(.dayspool(size: 12))
                    .foregroundStyle(.secondary)
            }
        } else if !childEvents.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                DaySpoolSectionHeader("Captured During This Session", count: childEvents.count)
                    .padding(.horizontal, 2)

                ForEach(childEvents) { child in
                    SurfaceCard(padding: 14, cornerRadius: 12) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                StatusPill(text: child.kind.title, tone: .dot(child.kind.tint))
                                Text(child.start.formatted(date: .omitted, time: .standard))
                                    .font(.dayspool(size: 11.5))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if !child.body.isEmpty {
                                    CopyButton(text: child.structuredOCR?.primaryText ?? child.body)
                                }
                            }
                            if let ocr = child.structuredOCR {
                                StructuredOCRBodyView(ocr: ocr, font: .dayspool(size: 13))
                            } else if !child.body.isEmpty {
                                Text(verbatim: child.body)
                                    .font(.dayspool(size: 13))
                                    .textSelection(.enabled)
                                    .lineSpacing(3)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Footer Actions

    private var footerActions: some View {
        HStack(spacing: 10) {
            if !event.bundleID.isEmpty && event.bundleID != "local.files" {
                let excluded = model.excludedApps.contains(event.bundleID)
                Button {
                    model.excludeApp(bundleID: event.bundleID)
                } label: {
                    Label(excluded ? "App Excluded" : "Exclude \(event.appName)", systemImage: excluded ? "eye.slash.fill" : "eye.slash")
                }
                .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                .controlSize(.small)
                .disabled(excluded)
            }

            Spacer()

            if let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Label("Delete Record", systemImage: "trash")
                }
                .buttonStyle(DaySpoolDestructivePillButtonStyle())
                .controlSize(.small)
            }
        }
        .padding(.top, 4)
    }
}

struct StructuredOCRBodyView: View {
    let ocr: StructuredOCR
    var font: Font = .caption
    @Environment(\.colorScheme) private var colorScheme
    @State private var showChrome = false

    private var chromeLineCount: Int {
        ocr.header.count + ocr.sidebar.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !ocr.main.isEmpty {
                Text(verbatim: ocr.main.joined(separator: "\n"))
                    .font(font)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .lineSpacing(3.5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !ocr.secondary.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("SECONDARY PANE")
                        .font(.dayspool(size: 9.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(.tertiary)
                    Text(verbatim: ocr.secondary.joined(separator: "\n"))
                        .font(.dayspool(size: 12))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineSpacing(2.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, ocr.main.isEmpty ? 0 : 4)
            }

            if chromeLineCount > 0 {
                if ocr.main.isEmpty && ocr.secondary.isEmpty {
                    chromeContent
                } else {
                    DisclosureGroup(isExpanded: $showChrome) {
                        chromeContent
                            .padding(.top, 6)
                    } label: {
                        Text("Window Chrome · \(chromeLineCount) \(chromeLineCount == 1 ? "line" : "lines")")
                            .font(.dayspool(size: 11, weight: .medium))
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
    }

    private var chromeContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !ocr.header.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("HEADER")
                        .font(.dayspool(size: 9.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(.tertiary)
                    Text(verbatim: ocr.header.joined(separator: " · "))
                        .font(.dayspool(size: 11))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if !ocr.sidebar.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SIDEBAR")
                        .font(.dayspool(size: 9.5, weight: .semibold))
                        .tracking(0.6)
                        .foregroundStyle(.tertiary)
                    Text(verbatim: ocr.sidebar.joined(separator: "\n"))
                        .font(.dayspool(size: 11))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(9)
        .background(
            DaySpoolPalette.subtleSurface(for: colorScheme),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
    }
}
