import AppKit
import SwiftUI

struct JournalView: View {
    @Bindable var model: DaySpoolModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openSettings) private var openSettings
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var eventID: String?
    @State private var blockID: String?
    @State private var reportID: String?
    @State private var pendingDelete: JournalEvent?
    @State private var pendingDeleteBlock: ActivityBlock?
    @State private var showDatePicker = false
    @State private var hoveredSidebarSection: SidebarSection?
    @State private var showSidebarEntrance = false
    @State private var sidebarFooterHeight: CGFloat = 68

    private var showsDateBar: Bool {
        switch model.activeSection {
        case .overview, .timeline, .files: true
        case .assistant, .reports: false
        }
    }

    var body: some View {
        if !model.accepted {
            WelcomeView(model: model)
        } else {
            NavigationSplitView(columnVisibility: $columnVisibility) {
                sidebar
            } detail: {
                detailContent
            }
            .navigationSplitViewStyle(.balanced)
            .toolbar {
                if showsDateBar {
                    ToolbarItem(placement: .navigation) {
                        dateNavigator
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        withAnimation(DaySpoolMotion.stateChange) {
                            model.togglePause()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(model.isRecording ? DaySpoolPalette.recordingEmerald : DaySpoolPalette.warmAmber)
                                .frame(width: 6.5, height: 6.5)
                            Text(model.isRecording ? "Recording" : "Paused")
                                .font(.dayspool(size: 12, weight: .medium))
                        }
                        .padding(.horizontal, 4)
                    }
                    .help(model.isRecording ? "Pause recording" : "Resume recording")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let error = model.captureError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                        Text(error)
                            .font(.dayspool(size: 12.5))
                            .lineLimit(2)
                        Spacer()
                        Button("Dismiss") {
                            withAnimation(DaySpoolMotion.toastExit) {
                                model.dismissCaptureError()
                            }
                        }
                        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(DaySpoolPalette.surfaceBackground(for: colorScheme))
                    .overlay(alignment: .top) {
                        Rectangle()
                            .fill(DaySpoolPalette.hairline(for: colorScheme))
                            .frame(height: 0.75)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(DaySpoolMotion.toastEnter, value: model.captureError)
            .confirmationDialog("Delete this record?", isPresented: Binding(
                get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }
            ), presenting: pendingDelete) { event in
                Button("Delete Record", role: .destructive) {
                    model.delete(event)
                    if eventID == event.id { eventID = nil }
                }
            } message: { event in
                Text(event.kind == .activity
                     ? "Text edits and OCR captures attached to this session will also be removed. Affected reports will be rebuilt."
                     : "Any AI reports that referenced this record will be rebuilt.")
            }
            .confirmationDialog("Delete this time block?", isPresented: Binding(
                get: { pendingDeleteBlock != nil }, set: { if !$0 { pendingDeleteBlock = nil } }
            ), presenting: pendingDeleteBlock) { block in
                Button("Delete Time Block", role: .destructive) {
                    model.deleteBlock(block)
                    if blockID == block.id { blockID = nil }
                }
            } message: { block in
                Text("All \(block.sessions.count) app segments, \(block.edits.count) text inputs, and \(block.ocrs.count) screen snapshots in this \(block.appName) block will be deleted.")
            }
        }
    }

    // MARK: - Editorial Matte Sidebar (Vupilo MediaBrowserSidebarView Pattern)

    private var sidebar: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                sidebarSectionHeader("JOURNAL", topPadding: 6)

                sidebarRow(
                    .overview,
                    title: "Overview",
                    icon: "chart.bar.xaxis",
                    badge: nil,
                    revealIndex: 0
                )
                sidebarRow(
                    .timeline,
                    title: "Timeline",
                    icon: "clock.arrow.trianglehead.counterclockwise.rotate.90",
                    badge: model.daySummary.activityCount > 0 ? model.daySummary.activityCount : nil,
                    revealIndex: 1
                )
                sidebarRow(
                    .files,
                    title: "File Activity",
                    icon: "folder.badge.gearshape",
                    badge: model.daySummary.fileCount > 0 ? model.daySummary.fileCount : nil,
                    revealIndex: 2
                )

                sidebarSectionHeader("INTELLIGENCE", topPadding: 16)

                sidebarRow(
                    .assistant,
                    title: "Assistant",
                    icon: "bubble.left.and.text.bubble.right",
                    badge: model.clarifications.isEmpty ? nil : model.clarifications.count,
                    revealIndex: 3
                )
                ForEach(Array(ReportKind.activeCases.enumerated()), id: \.element.id) { idx, kind in
                    let readyCount = model.reportList.filter { $0.period.kind == kind && $0.state == .ready }.count
                    sidebarRow(
                        .reports(kind),
                        title: kind.title,
                        icon: kind == .day ? "sun.max" : "calendar",
                        badge: readyCount > 0 ? readyCount : nil,
                        revealIndex: 4 + idx
                    )
                }
            }
            .padding(.horizontal, DaySpoolSidebarMetrics.outerHorizontalInset)
            .padding(.top, 4)
        }
        .contentMargins(.bottom, 36, for: .scrollContent)
        .mask {
            DaySpoolSidebarBottomFadeMask(clearBottomHeight: max(0, sidebarFooterHeight - 6))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            sidebarStatusFooter
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.height
                } action: { newHeight in
                    if newHeight > 0 { sidebarFooterHeight = newHeight }
                }
        }
        .background(DaySpoolPalette.sidebarBackground(for: colorScheme).ignoresSafeArea())
        .navigationTitle("DaySpool")
        .navigationSplitViewColumnWidth(min: 204, ideal: 222, max: 264)
        .task {
            guard !showSidebarEntrance else { return }
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled else { return }
            showSidebarEntrance = true
        }
    }

    private func sidebarSectionHeader(_ title: String, topPadding: CGFloat) -> some View {
        Text(title)
            .font(.dayspool(size: 10.5, weight: .semibold))
            .tracking(0.8)
            .foregroundStyle(DaySpoolSidebarMetrics.sectionHeaderColor(for: colorScheme))
            .padding(.horizontal, DaySpoolSidebarMetrics.rowHorizontalPadding)
            .padding(.top, topPadding)
            .padding(.bottom, 4)
    }

    private func sidebarRow(
        _ section: SidebarSection,
        title: String,
        icon: String,
        badge: Int?,
        revealIndex: Int
    ) -> some View {
        let isSelected = model.activeSection == section
        let isHovered = hoveredSidebarSection == section
        let shape = Capsule(style: .continuous)

        return Button {
            withAnimation(DaySpoolMotion.stateChange) {
                model.activeSection = section
            }
        } label: {
            HStack(spacing: DaySpoolSidebarMetrics.iconLabelSpacing) {
                Image(systemName: icon)
                    .font(.dayspool(size: 13.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(
                        isSelected
                            ? DaySpoolPalette.primaryInk(for: colorScheme)
                            : DaySpoolSidebarMetrics.unselectedIconColor(for: colorScheme)
                    )
                    .frame(width: DaySpoolSidebarMetrics.iconWidth)

                Text(title)
                    .font(.dayspool(size: 13.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(
                        isSelected
                            ? DaySpoolPalette.primaryInk(for: colorScheme)
                            : Color.primary.opacity(0.84)
                    )
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let badge {
                    Text("\(badge)")
                        .font(.dayspool(size: 11, weight: .medium))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .padding(.horizontal, 6.5)
                        .padding(.vertical, 1.5)
                        .background(
                            isSelected
                                ? DaySpoolPalette.subtleSurfaceStrong(for: colorScheme)
                                : DaySpoolPalette.subtleSurface(for: colorScheme),
                            in: Capsule()
                        )
                }
            }
            .padding(.horizontal, DaySpoolSidebarMetrics.rowHorizontalPadding)
            .padding(.vertical, DaySpoolSidebarMetrics.rowVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isSelected {
                    shape
                        .fill(
                            colorScheme == .dark
                                ? Color.white.opacity(0.11)
                                : DaySpoolPalette.surfaceBackground(for: colorScheme)
                        )
                        .shadow(
                            color: .black.opacity(colorScheme == .dark ? 0.28 : 0.055),
                            radius: 2.5,
                            y: 1
                        )
                } else if isHovered {
                    shape.fill(DaySpoolPalette.subtleSurface(for: colorScheme))
                }
            }
            .overlay {
                if isSelected {
                    shape.strokeBorder(
                        colorScheme == .dark
                            ? Color.white.opacity(0.10)
                            : Color.black.opacity(0.075),
                        lineWidth: DaySpoolRadius.hairline
                    )
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DaySpoolMotion.hover) {
                if hovering {
                    hoveredSidebarSection = section
                } else if hoveredSidebarSection == section {
                    hoveredSidebarSection = nil
                }
            }
        }
        .staggeredCardEntrance(
            isShowing: showSidebarEntrance,
            index: revealIndex,
            baseOffset: 10,
            offsetIncrement: 7,
            scale: 0.992,
            duration: 0.42,
            bounce: 0.14,
            delayStep: 0.022
        )
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var sidebarStatusFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !model.accessibilityGranted {
                Button {
                    model.requestAccessibility()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.dayspool(size: 11))
                            .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                        Text("Grant Accessibility")
                            .font(.dayspool(size: 11.5, weight: .medium))
                            .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        DaySpoolPalette.warmAmber.opacity(colorScheme == .dark ? 0.14 : 0.10),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(DaySpoolPalette.warmAmber.opacity(0.28), lineWidth: DaySpoolRadius.hairline)
                    }
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    PulsingDot(
                        color: model.isRecording ? DaySpoolPalette.recordingEmerald : DaySpoolPalette.warmAmber,
                        active: model.isRecording
                    )
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.isRecording ? "Recording" : "Paused")
                            .font(.dayspool(size: 12, weight: .semibold))
                        if let live = model.liveSession, model.isRecording {
                            Text(live.appName)
                                .font(.dayspool(size: 10.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        } else {
                            Text(DurationFormatter.compact(model.todaySummary.totalActiveSeconds) + " today")
                                .font(.dayspool(size: 10.5))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Spacer(minLength: 4)
                SidebarIconActionButton(
                    systemImage: model.isRecording ? "pause.fill" : "play.fill",
                    help: model.isRecording ? "Pause recording" : "Resume recording"
                ) {
                    withAnimation(DaySpoolMotion.stateChange) { model.togglePause() }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(DaySpoolPalette.surfaceBackground(for: colorScheme))
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0.22 : 0.045), radius: 4, y: 1.5)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
            }

            SidebarSettingsRow {
                openSettings()
            }
        }
        .padding(.horizontal, DaySpoolSidebarMetrics.outerHorizontalInset)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    // MARK: - Date Navigator Toolbar

    private var dateNavigator: some View {
        HStack(spacing: 2) {
            Button {
                withAnimation(DaySpoolMotion.stateChange) { model.goToPreviousDay() }
            } label: {
                Image(systemName: "chevron.left")
                    .font(.dayspool(size: 11.5, weight: .semibold))
            }
            .help("Previous day")

            Button {
                showDatePicker.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.dayspool(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                    Text(model.showAllDates && model.activeSection != .overview ? "All Dates" : model.selectedDayLabel)
                        .font(.dayspool(size: 12.5, weight: .semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
                .padding(.horizontal, 6)
            }
            .popover(isPresented: $showDatePicker, arrowEdge: .bottom) {
                datePickerPopover
            }

            Button {
                withAnimation(DaySpoolMotion.stateChange) { model.goToNextDay() }
            } label: {
                Image(systemName: "chevron.right")
                    .font(.dayspool(size: 11.5, weight: .semibold))
            }
            .disabled(!model.canGoNextDay)
            .help("Next day")

            if !model.isViewingToday || model.showAllDates {
                Button("Today") {
                    withAnimation(DaySpoolMotion.stateChange) { model.goToToday() }
                }
                .font(.dayspool(size: 11.5, weight: .semibold))
            }
        }
    }

    private var datePickerPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            DatePicker(
                "Select Day",
                selection: Binding(
                    get: { model.selectedDate },
                    set: {
                        model.showAllDates = false
                        model.selectedDate = $0
                        showDatePicker = false
                    }
                ),
                in: ...Date(),
                displayedComponents: .date
            )
            .datePickerStyle(.graphical)
            .labelsHidden()

            if !model.activeDays.isEmpty {
                Rectangle()
                    .fill(DaySpoolPalette.hairline(for: colorScheme))
                    .frame(height: 0.75)

                Text("RECENT ACTIVE DAYS")
                    .font(.dayspool(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.activeDays.prefix(8), id: \.self) { day in
                            let isSelected = !model.showAllDates && model.localCalendar.isDate(day, inSameDayAs: model.selectedDate)
                            Button {
                                model.showAllDates = false
                                model.selectedDate = day
                                showDatePicker = false
                            } label: {
                                Text(day.formatted(.dateTime.month(.abbreviated).day()))
                                    .font(.dayspool(size: 11.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? DaySpoolPalette.primaryInkInverse(for: colorScheme) : .primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .background(
                                        isSelected ? DaySpoolPalette.primaryInk(for: colorScheme) : DaySpoolPalette.subtleSurface(for: colorScheme),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 284)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
    }

    // MARK: - Detail Routing

    @ViewBuilder
    private var detailContent: some View {
        switch model.activeSection {
        case .overview:
            OverviewView(model: model)
        case .timeline:
            timelineWorkspace(isFilesOnly: false)
        case .files:
            timelineWorkspace(isFilesOnly: true)
        case .assistant:
            AssistantView(model: model)
        case .reports(let kind):
            ReportsView(model: model, kind: kind, selectedID: $reportID)
        }
    }

    // MARK: - Timeline & File Activity Workspace

    private func timelineWorkspace(isFilesOnly: Bool) -> some View {
        let isStory = !isFilesOnly && model.timelineMode == .story
        let selectedBlock: ActivityBlock? = {
            guard isStory else { return nil }
            for item in model.timelineBlocks {
                if case .activity(let block) = item, block.id == blockID { return block }
            }
            return nil
        }()
        let selected = model.journal.first { $0.id == eventID }
        let grouped = groupedByHour(model.journal)

        return HSplitView {
            VStack(spacing: 0) {
                timelineFilterHeader(isFilesOnly: isFilesOnly)

                Rectangle()
                    .fill(DaySpoolPalette.hairline(for: colorScheme))
                    .frame(height: 0.75)

                if isStory {
                    if model.timelineBlocks.isEmpty && !model.isLoadingJournal {
                        emptyTimelineState(isFilesOnly: false)
                    } else {
                        TimelineStoryFeedView(model: model, selectedBlockID: $blockID) { block in
                            pendingDeleteBlock = block
                        }
                    }
                } else if model.journal.isEmpty && !model.isLoadingJournal {
                    emptyTimelineState(isFilesOnly: isFilesOnly)
                } else {
                    rawEventFeed(grouped: grouped)
                }
            }
            .frame(minWidth: 380, idealWidth: 460)
            .background(DaySpoolPalette.canvasBackground(for: colorScheme))

            if isStory {
                if let selectedBlock {
                    ActivityBlockDetailView(
                        block: selectedBlock,
                        model: model,
                        onDeleteBlock: { pendingDeleteBlock = selectedBlock },
                        onDeleteEvent: { pendingDelete = $0 }
                    )
                    .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    emptyDetailPane(
                        icon: "clock.arrow.trianglehead.counterclockwise.rotate.90",
                        title: "Select a Time Block",
                        message: "Pick any activity block on the left to inspect windows visited, typed text, and screen captures."
                    )
                }
            } else if let selected {
                EventDetailView(event: selected, model: model) {
                    pendingDelete = selected
                }
                .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                emptyDetailPane(
                    icon: isFilesOnly ? "doc.text.magnifyingglass" : "text.magnifyingglass",
                    title: "Select a Record",
                    message: "Choose any record from the list to inspect its metadata and captured context."
                )
            }
        }
        .navigationTitle(isFilesOnly ? "File Activity" : "Timeline")
    }

    private func rawEventFeed(grouped: [HourSection]) -> some View {
        let generation = "\(model.selectedDayLabel)-\(model.showAllDates)-\(model.activeSection == .files)-\(model.search)"
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(grouped) { section in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(section.title)
                                .font(.dayspool(size: 11, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                            Spacer()
                            if section.activeSeconds > 0 {
                                Text(DurationFormatter.compact(section.activeSeconds))
                                    .font(.dayspool(size: 11, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundStyle(.tertiary)
                            }
                            Text("\(section.events.count)")
                                .font(.dayspool(size: 10.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
                        }
                        .padding(.horizontal, 4)

                        VStack(spacing: 4) {
                            ForEach(Array(section.events.enumerated()), id: \.element.id) { idx, event in
                                TimelineRowView(
                                    event: event,
                                    isSelected: eventID == event.id,
                                    onSelect: {
                                        withAnimation(DaySpoolMotion.stateChange) {
                                            eventID = event.id
                                        }
                                    }
                                )
                                .daySpoolListReveal(index: idx)
                                .contextMenu {
                                    if let path = event.fileChange?.path {
                                        if FileManager.default.fileExists(atPath: path) {
                                            Button("Reveal in Finder") {
                                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                                            }
                                        }
                                        Button("Copy Path") {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(path, forType: .string)
                                        }
                                    } else if !event.body.isEmpty {
                                        Button("Copy Text") {
                                            NSPasteboard.general.clearContents()
                                            NSPasteboard.general.setString(event.body, forType: .string)
                                        }
                                    }
                                    if !event.bundleID.isEmpty && event.bundleID != "local.files" {
                                        Button("Filter to \(event.appName)") {
                                            model.selectedAppFilter = event.bundleID
                                            model.selectedAppFilterName = event.appName
                                        }
                                        Button("Exclude \(event.appName)") {
                                            model.excludeApp(bundleID: event.bundleID)
                                        }
                                    }
                                    Divider()
                                    Button("Delete Record…", role: .destructive) {
                                        pendingDelete = event
                                    }
                                }
                            }
                        }
                    }
                }

                if model.hasMoreEvents {
                    HStack {
                        Spacer()
                        Button {
                            model.loadMoreEvents()
                        } label: {
                            if model.isLoadingJournal {
                                ProgressView().controlSize(.small)
                            } else {
                                Text("Load More Records")
                            }
                        }
                        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                        .controlSize(.small)
                        Spacer()
                    }
                    .padding(.vertical, 8)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
        }
        .daySpoolListSettling(generation: generation)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
    }

    private func emptyDetailPane(icon: String, title: String, message: String) -> some View {
        VStack(spacing: 12) {
            DaySpoolIconTile(systemImage: icon, size: .large)
            Text(title)
                .font(.dayspool(size: 15, weight: .semibold))
                .tracking(-0.2)
            Text(message)
                .font(.dayspool(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)
        }
        .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
    }

    private func timelineFilterHeader(isFilesOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                DaySpoolSearchField(
                    placeholder: isFilesOnly ? "Search filenames or paths…" : "Search apps, windows, text, OCR…",
                    text: $model.search,
                    isLoading: model.isLoadingJournal
                )

                Button {
                    withAnimation(DaySpoolMotion.stateChange) {
                        model.showAllDates.toggle()
                    }
                } label: {
                    Text("All Dates")
                        .font(.dayspool(size: 11.5, weight: model.showAllDates ? .semibold : .medium))
                        .foregroundStyle(model.showAllDates ? DaySpoolPalette.primaryInkInverse(for: colorScheme) : .secondary)
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                        .background(
                            model.showAllDates ? DaySpoolPalette.primaryInk(for: colorScheme) : DaySpoolPalette.subtleSurface(for: colorScheme),
                            in: RoundedRectangle(cornerRadius: DaySpoolRadius.control, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: DaySpoolRadius.control, style: .continuous)
                                .strokeBorder(
                                    model.showAllDates ? .clear : DaySpoolPalette.hairline(for: colorScheme),
                                    lineWidth: DaySpoolRadius.hairline
                                )
                        }
                }
                .buttonStyle(.plain)
                .help("Search across all recorded days")
            }

            if !isFilesOnly {
                HStack(spacing: 10) {
                    DaySpoolSegmentedControl(
                        options: TimelineMode.allCases,
                        selection: $model.timelineMode,
                        title: \.title
                    )
                    .frame(width: 164)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if model.timelineMode == .raw {
                                ForEach(EventKind.allCases) { kind in
                                    let active = model.timelineKinds.contains(kind)
                                    Button {
                                        withAnimation(DaySpoolMotion.stateChange) {
                                            model.toggleTimelineKind(kind)
                                        }
                                    } label: {
                                        HStack(spacing: 5) {
                                            Circle()
                                                .fill(active ? DaySpoolPalette.primaryInkInverse(for: colorScheme) : kind.tint)
                                                .frame(width: 5.5, height: 5.5)
                                            Text(kind.shortTitle)
                                                .font(.dayspool(size: 11.5, weight: active ? .semibold : .medium))
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .foregroundStyle(active ? DaySpoolPalette.primaryInkInverse(for: colorScheme) : .secondary)
                                        .background(
                                            active ? DaySpoolPalette.primaryInk(for: colorScheme) : DaySpoolPalette.subtleSurface(for: colorScheme),
                                            in: Capsule()
                                        )
                                        .overlay {
                                            Capsule().strokeBorder(
                                                active ? .clear : DaySpoolPalette.hairline(for: colorScheme),
                                                lineWidth: DaySpoolRadius.hairline
                                            )
                                        }
                                    }
                                    .buttonStyle(.plain)
                                }
                            } else {
                                let appBlocks = model.timelineBlocks.filter {
                                    if case .activity = $0 { return true }
                                    return false
                                }.count
                                let idleGaps = model.timelineBlocks.count - appBlocks
                                if appBlocks > 0 {
                                    Text("\(appBlocks) \(appBlocks == 1 ? "block" : "blocks")\(idleGaps > 0 ? " · \(idleGaps) away" : "")")
                                        .font(.dayspool(size: 11.5, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if let appName = model.selectedAppFilterName ?? model.selectedAppFilter {
                                filterChip("App: \(appName)") {
                                    withAnimation(DaySpoolMotion.stateChange) {
                                        model.selectedAppFilter = nil
                                        model.selectedAppFilterName = nil
                                    }
                                }
                            }

                            if let hour = model.selectedHourFilter {
                                filterChip(DurationFormatter.hourRange(hour)) {
                                    withAnimation(DaySpoolMotion.stateChange) {
                                        model.selectedHourFilter = nil
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
    }

    private func filterChip(_ title: String, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 5) {
            Text(title)
                .font(.dayspool(size: 11.5, weight: .medium))
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.dayspool(size: 8.5, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(DaySpoolPalette.primaryInkInverse(for: colorScheme))
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(DaySpoolPalette.primaryInk(for: colorScheme), in: Capsule())
    }

    private func emptyTimelineState(isFilesOnly: Bool) -> some View {
        VStack(spacing: 12) {
            DaySpoolIconTile(
                systemImage: model.search.isEmpty ? (isFilesOnly ? "folder.badge.questionmark" : "clock.arrow.circlepath") : "magnifyingglass",
                size: .large
            )
            Text(model.search.isEmpty ? (isFilesOnly ? "No File Activity" : "No Activity Recorded") : "No Matching Records")
                .font(.dayspool(size: 15, weight: .semibold))
                .tracking(-0.2)
            Text(emptyDescription(isFilesOnly: isFilesOnly))
                .font(.dayspool(size: 12.5))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 300)

            HStack(spacing: 8) {
                if !model.search.isEmpty || model.selectedAppFilter != nil || model.selectedHourFilter != nil {
                    Button("Clear Filters") { model.clearTimelineFilters() }
                        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                        .controlSize(.small)
                }
                if !model.showAllDates {
                    Button("Search All Dates") { model.showAllDates = true }
                        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                        .controlSize(.small)
                }
                if isFilesOnly && !model.filesEnabled {
                    SettingsLink { Text("Enable File Activity") }
                        .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                        .controlSize(.small)
                }
            }
            .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(DaySpoolPalette.canvasBackground(for: colorScheme))
    }

    private func emptyDescription(isFilesOnly: Bool) -> String {
        if !model.search.isEmpty {
            return "Try another keyword or turn on All Dates to widen your search."
        }
        if isFilesOnly {
            return model.filesEnabled
                ? "No file changes were recorded on \(model.selectedDayLabel)."
                : "Enable File Activity in Settings → Capture to start monitoring disk changes."
        }
        return "No events match the selected filters on \(model.selectedDayLabel)."
    }

    // MARK: - Hourly Grouping Helper

    private struct HourSection: Identifiable {
        let id: Date
        let title: String
        let events: [JournalEvent]
        let activeSeconds: TimeInterval
    }

    private func groupedByHour(_ events: [JournalEvent]) -> [HourSection] {
        let cal = model.localCalendar
        var order: [Date] = []
        var buckets: [Date: [JournalEvent]] = [:]
        for event in events {
            let bucketStart = cal.dateInterval(of: .hour, for: event.start)?.start ?? event.start
            if buckets[bucketStart] == nil { order.append(bucketStart) }
            buckets[bucketStart, default: []].append(event)
        }
        return order.map { start in
            let items = buckets[start] ?? []
            let hour = cal.component(.hour, from: start)
            let dayPrefix = model.showAllDates
                ? start.formatted(.dateTime.month(.abbreviated).day()) + " · "
                : ""
            let seconds = items.filter { $0.kind == .activity }.reduce(0.0) { $0 + $1.duration }
            return HourSection(
                id: start,
                title: dayPrefix + DurationFormatter.hourRange(hour),
                events: items,
                activeSeconds: seconds
            )
        }
    }
}

// MARK: - Sidebar Circular Hover Icon Button (Vupilo Pattern)

private struct SidebarIconActionButton: View {
    let systemImage: String
    let help: String
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.dayspool(size: 12, weight: .medium))
                .foregroundStyle(isHovered ? DaySpoolPalette.primaryInk(for: colorScheme) : .secondary)
                .frame(width: 26, height: 26)
                .background {
                    if isHovered {
                        Circle().fill(DaySpoolPalette.subtleSurface(for: colorScheme))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DaySpoolMotion.hover) { isHovered = hovering }
        }
        .help(help)
    }
}

private struct SidebarSettingsRow: View {
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let shape = Capsule(style: .continuous)
        Button(action: action) {
            HStack(spacing: DaySpoolSidebarMetrics.iconLabelSpacing) {
                Image(systemName: "gearshape")
                    .font(.dayspool(size: 13.5, weight: .regular))
                    .foregroundStyle(
                        isHovered
                            ? DaySpoolPalette.primaryInk(for: colorScheme)
                            : DaySpoolSidebarMetrics.unselectedIconColor(for: colorScheme)
                    )
                    .frame(width: DaySpoolSidebarMetrics.iconWidth)
                Text("Settings")
                    .font(.dayspool(size: 13.5, weight: .medium))
                    .foregroundStyle(
                        isHovered
                            ? DaySpoolPalette.primaryInk(for: colorScheme)
                            : Color.primary.opacity(0.80)
                    )
                Spacer(minLength: 0)
                Text("⌘,")
                    .font(.dayspool(size: 11, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, DaySpoolSidebarMetrics.rowHorizontalPadding)
            .padding(.vertical, DaySpoolSidebarMetrics.rowVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isHovered {
                    shape.fill(DaySpoolPalette.subtleSurface(for: colorScheme))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DaySpoolMotion.hover) { isHovered = hovering }
        }
        .help("Settings (⌘,)")
    }
}

// MARK: - Monochrome Timeline Row

struct TimelineRowView: View {
    let event: JournalEvent
    var isSelected: Bool = false
    var onSelect: (() -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let content = HStack(alignment: .top, spacing: 11) {
            ZStack(alignment: .bottomTrailing) {
                if let change = event.fileChange {
                    FileIconView(path: change.path, isBatch: change.action == .batch, size: 28)
                } else {
                    AppIconView(bundleID: event.bundleID, appName: event.appName, size: 28)
                }

                if event.kind != .activity {
                    Circle()
                        .fill(event.kind.tint)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().stroke(DaySpoolPalette.surfaceBackground(for: colorScheme), lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                }
            }
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: primaryTitle)
                        .font(.dayspool(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    if let change = event.fileChange {
                        rowBadge(change.action.shortLabel, dot: change.action.tint)
                    } else if event.kind != .activity {
                        rowBadge(event.kind.shortTitle, dot: event.kind.tint)
                    }

                    Spacer(minLength: 4)

                    Text(event.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                        .font(.dayspool(size: 11, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: subtitleText)
                        .font(.dayspool(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(event.kind == .edit || event.kind == .ocr ? 2 : 1)

                    Spacer(minLength: 4)

                    if event.kind == .activity && event.duration >= 1 {
                        Text(DurationFormatter.compact(event.duration))
                            .font(.dayspool(size: 10.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
                    } else if let change = event.fileChange, change.notifications > 1 {
                        Text("×\(change.notifications)")
                            .font(.dayspool(size: 10.5))
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .daySpoolCardRim(isSelected: isSelected, isHovered: isHovered, cornerRadius: 11)
        .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .onHover { hovering in
            withAnimation(DaySpoolMotion.hover) { isHovered = hovering }
        }

        if let onSelect {
            content.onTapGesture(perform: onSelect)
        } else {
            content
        }
    }

    private func rowBadge(_ text: String, dot: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(dot.opacity(0.9))
                .frame(width: 5, height: 5)
            Text(text)
                .font(.dayspool(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 1.5)
        .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
    }

    private var primaryTitle: String {
        if let change = event.fileChange {
            return change.name
        }
        return event.appName
    }

    private var subtitleText: String {
        if let change = event.fileChange {
            if let path = change.path {
                return (path as NSString).deletingLastPathComponent
            }
            return change.action.title
        }
        if !event.body.isEmpty {
            return event.body.replacingOccurrences(of: "\n", with: " ")
        }
        return event.window.isEmpty ? event.kind.title : event.window
    }
}
