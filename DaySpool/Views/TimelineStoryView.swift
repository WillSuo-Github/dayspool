import AppKit
import SwiftUI

struct TimelineStoryFeedView: View {
    let model: DaySpoolModel
    @Binding var selectedBlockID: String?
    var onDeleteBlock: (ActivityBlock) -> Void

    private var showDeviceBadges: Bool {
        let localID = model.localDeviceID
        var distinctIDs = Set<String>()
        for item in model.timelineBlocks {
            if case .activity(let block) = item, let devID = block.primaryDeviceID {
                distinctIDs.insert(devID)
                if devID != localID || distinctIDs.count > 1 { return true }
            }
        }
        return false
    }

    var body: some View {
        let showDevices = showDeviceBadges
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(Array(model.timelineBlocks.enumerated()), id: \.element.id) { index, item in
                    let isFirst = index == 0
                    let isLast = index == model.timelineBlocks.count - 1
                    switch item {
                    case .activity(let block):
                        ActivityBlockRow(
                            block: block,
                            showDeviceBadge: showDevices,
                            isRemoteDevice: block.primaryDeviceID != nil && block.primaryDeviceID != model.localDeviceID,
                            isSelected: selectedBlockID == block.id,
                            isFirst: isFirst,
                            isLast: isLast,
                            onSelect: { selectedBlockID = block.id },
                            onFilterApp: {
                                model.selectedAppFilter = block.bundleID
                                model.selectedAppFilterName = block.appName
                            },
                            onExcludeApp: { model.excludeApp(bundleID: block.bundleID) },
                            onDelete: { onDeleteBlock(block) }
                        )
                    case .idle(let gap):
                        IdleGapRow(gap: gap, isFirst: isFirst, isLast: isLast)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

// MARK: - Activity Block Row

private struct ActivityBlockRow: View {
    let block: ActivityBlock
    let showDeviceBadge: Bool
    let isRemoteDevice: Bool
    let isSelected: Bool
    let isFirst: Bool
    let isLast: Bool
    let onSelect: () -> Void
    let onFilterApp: () -> Void
    let onExcludeApp: () -> Void
    let onDelete: () -> Void

    @State private var isHovered = false

    private var accent: Color {
        AppVisualCache.shared.accentColor(for: block.bundleID.isEmpty ? block.appName : block.bundleID)
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Left Time + Vertical Rail
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(block.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    if block.end.timeIntervalSince(block.start) >= 60 {
                        Text(block.end.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(width: 40, alignment: .trailing)
                .padding(.top, 12)

                VStack(spacing: 0) {
                    Rectangle()
                        .fill(isFirst ? Color.clear : Color.primary.opacity(0.12))
                        .frame(width: 2, height: 14)
                    Circle()
                        .fill(accent)
                        .frame(width: 10, height: 10)
                        .overlay(
                            Circle()
                                .stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2)
                        )
                    Rectangle()
                        .fill(isLast ? Color.clear : Color.primary.opacity(0.12))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }
                .frame(width: 12)
            }

            // Right Activity Card
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .center, spacing: 10) {
                    AppIconView(bundleID: block.bundleID, appName: block.appName, size: 30)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(block.appName)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            if showDeviceBadge, let deviceName = block.primaryDeviceName {
                                HStack(spacing: 3) {
                                    Image(systemName: isRemoteDevice ? "desktopcomputer" : "laptopcomputer")
                                        .font(.system(size: 9, weight: .medium))
                                    Text(deviceName)
                                        .font(.caption2.weight(.medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(isRemoteDevice ? Color.blue : .secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    isRemoteDevice ? Color.blue.opacity(0.11) : Color.primary.opacity(0.06),
                                    in: Capsule()
                                )
                            }
                            Spacer(minLength: 4)
                            Text(DurationFormatter.compact(block.spanDuration))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(accent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(accent.opacity(0.12), in: Capsule())
                        }

                        if let window = block.primaryWindow {
                            HStack(spacing: 5) {
                                Text(verbatim: window)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if block.windows.count > 1 {
                                    Text("+\(block.windows.count - 1)")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.tertiary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(Color.primary.opacity(0.06), in: Capsule())
                                }
                            }
                        }
                    }
                }

                if let quote = block.primaryTypedPreview {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "text.quote")
                            .font(.caption2)
                            .foregroundStyle(EventKind.edit.tint)
                            .padding(.top, 2)
                        Text(verbatim: quote)
                            .font(.caption)
                            .foregroundStyle(.primary.opacity(0.86))
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(EventKind.edit.tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }

                if !block.edits.isEmpty || !block.ocrs.isEmpty {
                    HStack(spacing: 8) {
                        if !block.edits.isEmpty {
                            Label("\(block.edits.count) \(block.edits.count == 1 ? "text input" : "text inputs")",
                                  systemImage: "character.cursor.ibeam")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(EventKind.edit.tint)
                        }
                        if !block.ocrs.isEmpty {
                            Label("\(block.ocrs.count) \(block.ocrs.count == 1 ? "snapshot" : "snapshots")",
                                  systemImage: "text.viewfinder")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(isSelected
                          ? Color.accentColor.opacity(0.09)
                          : (isHovered ? Color(nsColor: .controlBackgroundColor).opacity(0.95) : Color(nsColor: .controlBackgroundColor)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        isSelected ? Color.accentColor.opacity(0.65) : Color.primary.opacity(isHovered ? 0.14 : 0.08),
                        lineWidth: isSelected ? 1.5 : 1
                    )
            )
            .padding(.bottom, 10)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onSelect)
        .onHover { isHovered = $0 }
        .contextMenu {
            if !block.bundleID.isEmpty && block.bundleID != "local.files" {
                Button("Filter to \(block.appName)", action: onFilterApp)
                Button("Exclude \(block.appName)", action: onExcludeApp)
                Divider()
            }
            Button("Delete Time Block…", role: .destructive, action: onDelete)
        }
    }
}

// MARK: - Idle / Away Gap Row

private struct IdleGapRow: View {
    let gap: IdleGap
    let isFirst: Bool
    let isLast: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text(gap.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 40, alignment: .trailing)

                VStack(spacing: 0) {
                    dashedSegment(hidden: isFirst)
                    Image(systemName: "moon.zzz.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                    dashedSegment(hidden: isLast)
                }
                .frame(width: 12)
            }

            HStack(spacing: 8) {
                Text("Away · No computer activity")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Text("\(gap.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))) – \(gap.end.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                Spacer()
                Text(DurationFormatter.compact(gap.duration))
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    .foregroundStyle(Color.primary.opacity(0.12))
            )
            .padding(.bottom, 10)
        }
    }

    private func dashedSegment(hidden: Bool) -> some View {
        Rectangle()
            .fill(hidden ? Color.clear : Color.primary.opacity(0.1))
            .frame(width: 2, height: 12)
    }
}

// MARK: - Activity Block Detail Inspector

struct ActivityBlockDetailView: View {
    let block: ActivityBlock
    let model: DaySpoolModel
    var onDeleteBlock: () -> Void
    var onDeleteEvent: (JournalEvent) -> Void

    @State private var showOCR = false

    private var accent: Color {
        AppVisualCache.shared.accentColor(for: block.bundleID.isEmpty ? block.appName : block.bundleID)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerCard

                if !block.windows.isEmpty {
                    windowsCard
                }

                if !block.edits.isEmpty {
                    typedTextSection
                }

                if !block.ocrs.isEmpty {
                    ocrSection
                }

                if block.windows.isEmpty && block.edits.isEmpty && block.ocrs.isEmpty {
                    SurfaceCard(padding: 20) {
                        HStack(spacing: 10) {
                            Image(systemName: "info.circle")
                                .foregroundStyle(.secondary)
                            Text("Only app foreground time was recorded during this period.")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }

                footerActions
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onChange(of: block.id) {
            showOCR = false
        }
    }

    private var headerCard: some View {
        SurfaceCard(padding: 18) {
            HStack(alignment: .top, spacing: 14) {
                AppIconView(bundleID: block.bundleID, appName: block.appName, size: 46)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        StatusPill(text: DurationFormatter.detailed(block.spanDuration), icon: "clock.fill", tint: accent)
                        if block.sessions.count > 1 {
                            StatusPill(text: "\(block.sessions.count) segments", tint: .secondary)
                        }
                        if let device = block.primaryDeviceName {
                            StatusPill(text: device, icon: "laptopcomputer", tint: .secondary)
                        }
                    }

                    Text(block.appName)
                        .font(.title2.weight(.semibold))

                    Text("\(block.start.formatted(date: .abbreviated, time: .shortened)) – \(block.end.formatted(date: .omitted, time: .shortened))")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var windowsCard: some View {
        SurfaceCard(padding: 16) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label("Windows & Tabs", systemImage: "macwindow.on.rectangle")
                        .font(.headline)
                    Spacer()
                    Text("\(block.windows.count)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(block.windows) { window in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Circle()
                                .fill(accent.opacity(0.75))
                                .frame(width: 6, height: 6)
                            Text(verbatim: window.title)
                                .font(.callout)
                                .textSelection(.enabled)
                                .lineLimit(2)
                            Spacer(minLength: 8)
                            if window.duration >= 1 {
                                Text(DurationFormatter.compact(window.duration))
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var typedTextSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("What You Typed", systemImage: "character.cursor.ibeam")
                    .font(.headline)
                    .foregroundStyle(EventKind.edit.tint)
                StatusPill(text: "\(block.edits.count)", tint: EventKind.edit.tint)
                Spacer()
            }

            ForEach(block.edits) { edit in
                SurfaceCard(padding: 14, cornerRadius: 11) {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(edit.start.formatted(date: .omitted, time: .standard))
                                .font(.caption.weight(.medium).monospacedDigit())
                                .foregroundStyle(.secondary)
                            if !edit.window.isEmpty {
                                Text("· \(edit.window)")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            CopyButton(text: edit.body)
                            Button(role: .destructive) {
                                onDeleteEvent(edit)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.secondary)
                            .help("Delete this text input")
                        }
                        Text(verbatim: edit.body)
                            .font(.body)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private var ocrSection: some View {
        SurfaceCard(padding: 14, cornerRadius: 11) {
            DisclosureGroup(isExpanded: $showOCR) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(block.ocrs) { ocr in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(ocr.start.formatted(date: .omitted, time: .standard))
                                    .font(.caption.weight(.medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                Spacer()
                                CopyButton(text: ocr.structuredOCR?.primaryText ?? ocr.body)
                                Button(role: .destructive) {
                                    onDeleteEvent(ocr)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .foregroundStyle(.secondary)
                            }
                            if let structured = ocr.structuredOCR {
                                StructuredOCRBodyView(ocr: structured, font: .caption)
                            } else {
                                Text(verbatim: ocr.body)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
                .padding(.top, 10)
            } label: {
                HStack(spacing: 8) {
                    Label("Screen Snapshots (OCR)", systemImage: "text.viewfinder")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    StatusPill(text: "\(block.ocrs.count)", tint: EventKind.ocr.tint)
                    Spacer()
                    Text(showOCR ? "Hide" : "Show")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var footerActions: some View {
        HStack(spacing: 10) {
            if !block.bundleID.isEmpty && block.bundleID != "local.files" {
                let excluded = model.excludedApps.contains(block.bundleID)
                Button {
                    model.excludeApp(bundleID: block.bundleID)
                } label: {
                    Label(excluded ? "App Excluded" : "Exclude \(block.appName)",
                          systemImage: excluded ? "eye.slash.fill" : "eye.slash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(excluded)
            }

            Spacer()

            Button(role: .destructive, action: onDeleteBlock) {
                Label("Delete Time Block", systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.top, 4)
    }
}
