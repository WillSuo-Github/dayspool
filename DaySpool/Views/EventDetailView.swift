import AppKit
import SwiftUI

struct EventDetailView: View {
    let event: JournalEvent
    let model: DaySpoolModel
    var onDelete: (() -> Void)? = nil
    @State private var childEvents: [JournalEvent] = []
    @State private var loadingChildren = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard
                metadataStrip

                if let change = event.fileChange {
                    fileDetailsCard(change)
                } else if let ocr = event.structuredOCR {
                    structuredOCRCard(ocr)
                } else if !event.body.isEmpty {
                    contentCard(title: event.kind == .edit ? "Captured Text Edit" : "Recognized Screen Text",
                                text: event.body,
                                tint: event.kind.tint)
                }

                if event.kind == .activity {
                    sessionContextSection
                }

                footerActions
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task(id: event.id) {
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
        SurfaceCard(padding: 16) {
            HStack(alignment: .top, spacing: 14) {
                if let change = event.fileChange {
                    FileIconView(path: change.path, isBatch: change.action == .batch, size: 42)
                } else {
                    AppIconView(bundleID: event.bundleID, appName: event.appName, size: 42)
                }

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        StatusPill(text: event.kind.title, icon: event.kind.icon, tint: event.kind.tint)
                        if let change = event.fileChange {
                            StatusPill(text: change.action.shortLabel, icon: change.action.icon, tint: change.action.tint)
                        } else if event.kind == .activity {
                            StatusPill(text: DurationFormatter.detailed(event.duration), icon: "timer", tint: .secondary)
                        }
                    }

                    Text(verbatim: event.fileChange?.name ?? event.appName)
                        .font(.title3.weight(.semibold))
                        .textSelection(.enabled)

                    if !event.window.isEmpty {
                        Text(verbatim: event.window)
                            .font(.callout)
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
        SurfaceCard(padding: 12, cornerRadius: 10) {
            HStack(spacing: 18) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Started")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Text(event.start.formatted(date: .abbreviated, time: .standard))
                        .font(.caption.weight(.medium).monospacedDigit())
                }

                if event.end > event.start {
                    Divider().frame(height: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Ended")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text(event.end.formatted(date: .omitted, time: .standard))
                            .font(.caption.weight(.medium).monospacedDigit())
                    }
                }

                if let deviceName = event.deviceName, !deviceName.isEmpty {
                    Divider().frame(height: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Device")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Label(deviceName, systemImage: "laptopcomputer")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                if !event.bundleID.isEmpty && event.bundleID != "local.files" {
                    Divider().frame(height: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Bundle ID")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        Text(event.bundleID)
                            .font(.caption.monospaced())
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

    // MARK: - File Details

    private func fileDetailsCard(_ change: FileChange) -> some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 12) {
                Text("File Details")
                    .font(.headline)

                Text(change.action.title)
                    .font(.subheadline.weight(.medium))

                if let path = change.path {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Path")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(verbatim: path)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }

                if change.notifications > 1 {
                    Label("\(change.notifications) filesystem notifications merged", systemImage: "square.stack.3d.up")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                if change.action == .incomplete {
                    Label("Some disk events were skipped during a heavy burst of filesystem activity.", systemImage: "exclamationmark.triangle")
                        .font(.callout)
                        .foregroundStyle(.orange)
                }

                if let path = change.path {
                    HStack(spacing: 8) {
                        if FileManager.default.fileExists(atPath: path) {
                            Button {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                            } label: {
                                Label("Reveal in Finder", systemImage: "folder")
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        } else {
                            StatusPill(text: "File no longer on disk", icon: "questionmark.folder", tint: .secondary)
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
        return SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Recognized Screen Text", systemImage: event.kind.icon)
                        .font(.headline)
                        .foregroundStyle(event.kind.tint)
                    StatusPill(text: "Structured", tint: event.kind.tint)
                    Spacer()
                    Text("\(primary.count) chars")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    CopyButton(text: primary)
                }
                Divider()
                StructuredOCRBodyView(ocr: ocr, font: .body)
            }
        }
    }

    private func contentCard(title: String, text: String, tint: Color) -> some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(title, systemImage: event.kind.icon)
                        .font(.headline)
                        .foregroundStyle(tint)
                    Spacer()
                    Text("\(text.count) chars")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    CopyButton(text: text)
                }
                Divider()
                Text(verbatim: text)
                    .font(.system(.body, design: .default))
                    .textSelection(.enabled)
                    .lineSpacing(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Attached Session Context (Text Edits & OCR inside an Activity)

    @ViewBuilder
    private var sessionContextSection: some View {
        if loadingChildren {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading captured context for this session…")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } else if !childEvents.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Captured During This Session")
                        .font(.headline)
                    StatusPill(text: "\(childEvents.count)", tint: .secondary)
                    Spacer()
                }
                ForEach(childEvents) { child in
                    SurfaceCard(padding: 14, cornerRadius: 10) {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                StatusPill(text: child.kind.title, icon: child.kind.icon, tint: child.kind.tint)
                                Text(child.start.formatted(date: .omitted, time: .standard))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                if !child.body.isEmpty {
                                    CopyButton(text: child.structuredOCR?.primaryText ?? child.body)
                                }
                            }
                            if let ocr = child.structuredOCR {
                                StructuredOCRBodyView(ocr: ocr, font: .callout)
                            } else if !child.body.isEmpty {
                                Text(verbatim: child.body)
                                    .font(.callout)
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
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(excluded)
            }

            Spacer()

            if let onDelete {
                Button(role: .destructive, action: onDelete) {
                    Label("Delete Record", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.top, 4)
    }
}

struct StructuredOCRBodyView: View {
    let ocr: StructuredOCR
    var font: Font = .caption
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
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if !ocr.secondary.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Secondary Pane")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                    Text(verbatim: ocr.secondary.joined(separator: "\n"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineSpacing(2)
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
                            .font(.caption2.weight(.medium))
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
                    Text("Header")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                    Text(verbatim: ocr.header.joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if !ocr.sidebar.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Sidebar")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                    Text(verbatim: ocr.sidebar.joined(separator: "\n"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(8)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}
