import AppKit
import SwiftUI

struct TimelineStoryFeedView: View {
    let model: DaySpoolModel
    @Binding var selectedBlockID: String?
    var onDeleteBlock: (ActivityBlock) -> Void
    @Environment(\.colorScheme) private var colorScheme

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
        let generation = "\(model.selectedDayLabel)-\(model.showAllDates)-\(model.search)-\(model.selectedAppFilter ?? "")-\(model.selectedHourFilter ?? -1)"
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
                            onSelect: {
                                selectedBlockID = block.id
                            },
                            onFilterApp: {
                                model.selectedAppFilter = block.bundleID
                                model.selectedAppFilterName = block.appName
                            },
                            onExcludeApp: { model.excludeApp(bundleID: block.bundleID) },
                            onDelete: { onDeleteBlock(block) }
                        )
                        .daySpoolListReveal(index: index)
                    case .idle(let gap):
                        IdleGapRow(gap: gap, isFirst: isFirst, isLast: isLast)
                            .daySpoolListReveal(index: index)
                    }
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 14)
        }
        .daySpoolListSettling(generation: generation)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
    }
}

// MARK: - Monochrome Editorial Activity Block Row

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

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Left Time + Minimalist Vertical Rail
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(block.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                        .font(.dayspool(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? Color.primary : Color.primary.opacity(0.84))
                    if block.end.timeIntervalSince(block.start) >= 60 {
                        Text(block.end.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                            .font(.dayspool(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                }
                .frame(width: 40, alignment: .trailing)
                .padding(.top, 12)

                VStack(spacing: 0) {
                    Rectangle()
                        .fill(isFirst ? Color.clear : DaySpoolPalette.hairline(for: colorScheme))
                        .frame(width: 1.5, height: 15)
                    Circle()
                        .fill(
                            isSelected
                                ? DaySpoolPalette.primaryInk(for: colorScheme)
                                : (isHovered ? Color.primary.opacity(0.55) : Color.primary.opacity(0.28))
                        )
                        .frame(width: isSelected ? 9 : 7.5, height: isSelected ? 9 : 7.5)
                        .overlay {
                            Circle()
                                .stroke(DaySpoolPalette.canvasBackground(for: colorScheme), lineWidth: 2)
                        }
                        .animation(DaySpoolMotion.stateChange, value: isSelected)
                    Rectangle()
                        .fill(isLast ? Color.clear : DaySpoolPalette.hairline(for: colorScheme))
                        .frame(width: 1.5)
                        .frame(maxHeight: .infinity)
                }
                .frame(width: 12)
            }

            // Right Activity Card
            VStack(alignment: .leading, spacing: 9) {
                HStack(alignment: .center, spacing: 10) {
                    AppIconView(bundleID: block.bundleID, appName: block.appName, size: 30)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(block.appName)
                                .font(.dayspool(size: 13.5, weight: .semibold))
                                .lineLimit(1)

                            if showDeviceBadge, let deviceName = block.primaryDeviceName {
                                HStack(spacing: 3) {
                                    Image(systemName: isRemoteDevice ? "desktopcomputer" : "laptopcomputer")
                                        .font(.dayspool(size: 9, weight: .medium))
                                    Text(deviceName)
                                        .font(.dayspool(size: 10, weight: .medium))
                                        .lineLimit(1)
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
                            }

                            Spacer(minLength: 4)

                            Text(DurationFormatter.compact(block.spanDuration))
                                .font(.dayspool(size: 11, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(
                                    isSelected
                                        ? DaySpoolPalette.primaryInkInverse(for: colorScheme)
                                        : .primary.opacity(0.80)
                                )
                                .padding(.horizontal, 7.5)
                                .padding(.vertical, 2.5)
                                .background(
                                    isSelected
                                        ? DaySpoolPalette.primaryInk(for: colorScheme)
                                        : DaySpoolPalette.subtleSurface(for: colorScheme),
                                    in: Capsule()
                                )
                        }

                        if let window = block.primaryWindow {
                            HStack(spacing: 5) {
                                Text(verbatim: window)
                                    .font(.dayspool(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                if block.windows.count > 1 {
                                    Text("+\(block.windows.count - 1)")
                                        .font(.dayspool(size: 10, weight: .semibold))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1)
                                        .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
                                }
                            }
                        }
                    }
                }

                if let quote = block.primaryTypedPreview {
                    HStack(alignment: .top, spacing: 8) {
                        RoundedRectangle(cornerRadius: 1)
                            .fill(Color.primary.opacity(0.24))
                            .frame(width: 2)
                        Text(verbatim: quote)
                            .font(.dayspool(size: 11.5))
                            .foregroundStyle(.primary.opacity(0.82))
                            .lineLimit(2)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                if !block.edits.isEmpty || !block.ocrs.isEmpty {
                    HStack(spacing: 10) {
                        if !block.edits.isEmpty {
                            Label("\(block.edits.count) \(block.edits.count == 1 ? "text input" : "text inputs")",
                                  systemImage: "character.cursor.ibeam")
                                .font(.dayspool(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        if !block.ocrs.isEmpty {
                            Label("\(block.ocrs.count) \(block.ocrs.count == 1 ? "snapshot" : "snapshots")",
                                  systemImage: "text.viewfinder")
                                .font(.dayspool(size: 10.5, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                }
            }
            .padding(13)
            .frame(maxWidth: .infinity, alignment: .leading)
            .daySpoolCardRim(isSelected: isSelected, isHovered: isHovered, cornerRadius: 12)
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
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HStack(alignment: .center, spacing: 8) {
                Text(gap.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                    .font(.dayspool(size: 10.5))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .frame(width: 40, alignment: .trailing)

                VStack(spacing: 0) {
                    dashedSegment(hidden: isFirst)
                    Image(systemName: "moon.zzz")
                        .font(.dayspool(size: 9.5))
                        .foregroundStyle(.tertiary)
                        .frame(width: 14, height: 14)
                    dashedSegment(hidden: isLast)
                }
                .frame(width: 12)
            }

            HStack(spacing: 8) {
                Text("Away")
                    .font(.dayspool(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text("\(gap.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))) – \(gap.end.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))")
                    .font(.dayspool(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(.tertiary)
                Spacer()
                Text(DurationFormatter.compact(gap.duration))
                    .font(.dayspool(size: 10.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7.5)
                    .padding(.vertical, 2)
                    .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(style: StrokeStyle(lineWidth: 0.85, dash: [4, 4]))
                    .foregroundStyle(DaySpoolPalette.hairlineStrong(for: colorScheme))
            )
            .padding(.bottom, 10)
        }
    }

    private func dashedSegment(hidden: Bool) -> some View {
        Rectangle()
            .fill(hidden ? Color.clear : DaySpoolPalette.hairline(for: colorScheme))
            .frame(width: 1.5, height: 12)
    }
}

// MARK: - Activity Block Detail Inspector

struct ActivityBlockDetailView: View {
    let block: ActivityBlock
    let model: DaySpoolModel
    var onDeleteBlock: () -> Void
    var onDeleteEvent: (JournalEvent) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var showOCR = false
    @State private var showEntrance = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                headerCard
                    .staggeredCardEntrance(isShowing: showEntrance, index: 0, baseOffset: 14, offsetIncrement: 14, duration: 0.42, bounce: 0.18)

                if !block.windows.isEmpty {
                    windowsCard
                        .staggeredCardEntrance(isShowing: showEntrance, index: 1, baseOffset: 14, offsetIncrement: 14, duration: 0.42, bounce: 0.18)
                }

                if !block.edits.isEmpty {
                    typedTextSection
                        .staggeredCardEntrance(isShowing: showEntrance, index: 2, baseOffset: 14, offsetIncrement: 14, duration: 0.42, bounce: 0.18)
                }

                if !block.ocrs.isEmpty {
                    ocrSection
                        .staggeredCardEntrance(isShowing: showEntrance, index: 3, baseOffset: 14, offsetIncrement: 14, duration: 0.42, bounce: 0.18)
                }

                if block.windows.isEmpty && block.edits.isEmpty && block.ocrs.isEmpty {
                    SurfaceCard(padding: 18) {
                        HStack(spacing: 10) {
                            DaySpoolIconTile(systemImage: "info.circle", size: .compact)
                            Text("Only app foreground time was recorded during this period.")
                                .font(.dayspool(size: 13))
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .staggeredCardEntrance(isShowing: showEntrance, index: 1, baseOffset: 14, offsetIncrement: 14, duration: 0.42, bounce: 0.18)
                }

                footerActions
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
        .task(id: block.id) {
            showOCR = false
            var tx = Transaction(animation: nil)
            tx.disablesAnimations = true
            withTransaction(tx) { showEntrance = false }
            try? await Task.sleep(for: .milliseconds(25))
            guard !Task.isCancelled else { return }
            showEntrance = true
        }
    }

    private var headerCard: some View {
        SurfaceCard(padding: 20, cornerRadius: DaySpoolRadius.panel) {
            HStack(alignment: .top, spacing: 14) {
                AppIconView(bundleID: block.bundleID, appName: block.appName, size: 46)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 6) {
                        StatusPill(text: DurationFormatter.detailed(block.spanDuration), icon: "clock", tone: .ink)
                        if block.sessions.count > 1 {
                            StatusPill(text: "\(block.sessions.count) segments", tone: .neutral)
                        }
                        if let device = block.primaryDeviceName {
                            StatusPill(text: device, icon: "laptopcomputer", tone: .neutral)
                        }
                    }

                    Text(block.appName)
                        .font(.dayspool(size: 21, weight: .bold))
                        .tracking(-0.4)

                    Text("\(block.start.formatted(date: .abbreviated, time: .shortened)) – \(block.end.formatted(date: .omitted, time: .shortened))")
                        .font(.dayspool(size: 12.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private var windowsCard: some View {
        SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 12) {
                DaySpoolSectionHeader("Windows & Tabs", count: block.windows.count)

                VStack(alignment: .leading, spacing: 8) {
                    ForEach(block.windows) { window in
                        HStack(alignment: .firstTextBaseline, spacing: 9) {
                            Circle()
                                .fill(Color.primary.opacity(0.32))
                                .frame(width: 5, height: 5)
                            Text(verbatim: window.title)
                                .font(.dayspool(size: 12.5))
                                .textSelection(.enabled)
                                .lineLimit(2)
                            Spacer(minLength: 8)
                            if window.duration >= 1 {
                                Text(DurationFormatter.compact(window.duration))
                                    .font(.dayspool(size: 11.5, weight: .medium))
                                    .monospacedDigit()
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
            DaySpoolSectionHeader("What You Typed", count: block.edits.count)
                .padding(.horizontal, 2)

            ForEach(block.edits) { edit in
                SurfaceCard(padding: 15, cornerRadius: 12) {
                    VStack(alignment: .leading, spacing: 9) {
                        HStack {
                            Text(edit.start.formatted(date: .omitted, time: .standard))
                                .font(.dayspool(size: 11.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            if !edit.window.isEmpty {
                                Text("· \(edit.window)")
                                    .font(.dayspool(size: 11.5))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            CopyButton(text: edit.body)
                            Button(role: .destructive) {
                                onDeleteEvent(edit)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.dayspool(size: 11.5))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .help("Delete this text input")
                        }
                        Text(verbatim: edit.body)
                            .font(.dayspool(size: 13.5))
                            .lineSpacing(4)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private var ocrSection: some View {
        SurfaceCard(padding: 16, cornerRadius: 12) {
            DisclosureGroup(isExpanded: $showOCR) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(block.ocrs) { ocr in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(ocr.start.formatted(date: .omitted, time: .standard))
                                    .font(.dayspool(size: 11.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                Spacer()
                                CopyButton(text: ocr.structuredOCR?.primaryText ?? ocr.body)
                                Button(role: .destructive) {
                                    onDeleteEvent(ocr)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.dayspool(size: 11.5))
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.borderless)
                            }
                            if let structured = ocr.structuredOCR {
                                StructuredOCRBodyView(ocr: structured, font: .dayspool(size: 12))
                            } else {
                                Text(verbatim: ocr.body)
                                    .font(.dayspool(size: 12))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(10)
                        .background(
                            DaySpoolPalette.subtleSurface(for: colorScheme),
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                    }
                }
                .padding(.top, 10)
            } label: {
                HStack(spacing: 8) {
                    Text("Screen Snapshots (OCR)")
                        .font(.dayspool(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                    StatusPill(text: "\(block.ocrs.count)", tone: .neutral)
                    Spacer()
                    Text(showOCR ? "Hide" : "Show")
                        .font(.dayspool(size: 11.5))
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
                .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                .controlSize(.small)
                .disabled(excluded)
            }

            Spacer()

            Button(role: .destructive, action: onDeleteBlock) {
                Label("Delete Time Block", systemImage: "trash")
            }
            .buttonStyle(DaySpoolDestructivePillButtonStyle())
            .controlSize(.small)
        }
        .padding(.top, 4)
    }
}
