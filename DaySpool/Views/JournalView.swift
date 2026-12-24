import AppKit
import SwiftUI

struct JournalView: View {
    @Bindable var model: DaySpoolModel
    @State private var eventID: String?
    @State private var blockID: String?
    @State private var reportID: String?
    @State private var pendingDelete: JournalEvent?
    @State private var pendingDeleteBlock: ActivityBlock?
    @State private var showDatePicker = false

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
            NavigationSplitView {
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
                ToolbarItemGroup(placement: .primaryAction) {
                    Button(action: model.togglePause) {
                        Label(model.isRecording ? "Pause" : "Resume",
                              systemImage: model.isRecording ? "pause.circle.fill" : "play.circle.fill")
                    }
                    .tint(model.isRecording ? .secondary : .green)
                    .help(model.isRecording ? "Pause recording" : "Resume recording")

                    SettingsLink {
                        Label("Settings", systemImage: "gearshape")
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let error = model.captureError {
                    HStack(spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.callout)
                            .lineLimit(2)
                        Spacer()
                        Button("Dismiss") { model.dismissCaptureError() }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.regularMaterial)
                    .overlay(alignment: .top) { Divider() }
                }
            }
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

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(spacing: 0) {
            List(selection: Binding<SidebarSection?>(
                get: { model.activeSection },
                set: { if let section = $0 { model.activeSection = section } }
            )) {
                Section("Journal") {
                    sidebarRow(.overview, title: "Overview", icon: "chart.bar.xaxis", badge: nil)
                    sidebarRow(.timeline, title: "Timeline", icon: "clock.arrow.trianglehead.counterclockwise.rotate.90",
                               badge: model.daySummary.activityCount > 0 ? model.daySummary.activityCount : nil)
                    sidebarRow(.files, title: "File Activity", icon: "folder.badge.gearshape",
                               badge: model.daySummary.fileCount > 0 ? model.daySummary.fileCount : nil)
                }

                Section("AI Reports") {
                    sidebarRow(
                        .assistant,
                        title: "Assistant",
                        icon: "bubble.left.and.text.bubble.right",
                        badge: model.clarifications.isEmpty ? nil : model.clarifications.count
                    )
                    ForEach(ReportKind.activeCases) { kind in
                        let readyCount = model.reportList.filter { $0.period.kind == kind && $0.state == .ready }.count
                        sidebarRow(
                            .reports(kind),
                            title: kind.title,
                            icon: kind == .day ? "sun.max" : "calendar",
                            badge: readyCount > 0 ? readyCount : nil
                        )
                    }
                }
            }
            .listStyle(.sidebar)

            Divider()
            sidebarStatusFooter
        }
        .navigationSplitViewColumnWidth(min: 195, ideal: 215, max: 250)
    }

    private func sidebarRow(_ section: SidebarSection, title: String, icon: String, badge: Int?, badgeAccent: Bool = false) -> some View {
        HStack {
            Label(title, systemImage: icon)
            Spacer()
            if let badge {
                Text("\(badge)")
                    .font(.caption2.weight(badgeAccent ? .semibold : .medium).monospacedDigit())
                    .foregroundStyle(badgeAccent ? .white : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(badgeAccent ? Color.orange : Color.primary.opacity(0.07), in: Capsule())
            }
        }
        .tag(section)
    }

    private var sidebarStatusFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                PulsingDot(color: model.isRecording ? .green : .orange, active: model.isRecording)
                VStack(alignment: .leading, spacing: 1) {
                    Text(model.isRecording ? "Recording" : "Paused")
                        .font(.caption.weight(.semibold))
                    if let live = model.liveSession, model.isRecording {
                        Text(live.appName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text(DurationFormatter.compact(model.todaySummary.totalActiveSeconds) + " today")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button(action: model.togglePause) {
                    Image(systemName: model.isRecording ? "pause.fill" : "play.fill")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .help(model.isRecording ? "Pause recording" : "Resume recording")
            }

            if !model.accessibilityGranted {
                Button {
                    model.requestAccessibility()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text("Grant Accessibility")
                            .font(.caption2.weight(.medium))
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
    }

    // MARK: - Date Navigator Toolbar

    private var dateNavigator: some View {
        HStack(spacing: 4) {
            Button(action: model.goToPreviousDay) {
                Image(systemName: "chevron.left")
            }
            .help("Previous day")

            Button {
                showDatePicker.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "calendar")
                        .font(.caption)
                    Text(model.showAllDates && model.activeSection != .overview ? "All Dates" : model.selectedDayLabel)
                        .font(.callout.weight(.medium))
                        .monospacedDigit()
                }
                .padding(.horizontal, 6)
            }
            .popover(isPresented: $showDatePicker, arrowEdge: .bottom) {
                datePickerPopover
            }

            Button(action: model.goToNextDay) {
                Image(systemName: "chevron.right")
            }
            .disabled(!model.canGoNextDay)
            .help("Next day")

            if !model.isViewingToday || model.showAllDates {
                Button("Today") {
                    model.goToToday()
                }
                .font(.caption.weight(.medium))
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
                Divider()
                Text("Recent Active Days")
                    .font(.caption.weight(.semibold))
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
                                    .font(.caption.weight(.medium))
                            }
                            .buttonStyle(.bordered)
                            .tint(isSelected ? .accentColor : nil)
                            .controlSize(.small)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 280)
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
                Divider()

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
                    List(selection: $eventID) {
                        ForEach(grouped) { section in
                            Section {
                                ForEach(section.events) { event in
                                    TimelineRowView(event: event, isSelected: eventID == event.id)
                                        .tag(event.id)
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
                            } header: {
                                HStack {
                                    Text(section.title)
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    if section.activeSeconds > 0 {
                                        Text(DurationFormatter.compact(section.activeSeconds))
                                            .font(.caption2.weight(.medium).monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                    Text("\(section.events.count)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.vertical, 2)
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
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                Spacer()
                            }
                            .padding(.vertical, 10)
                            .listRowSeparator(.hidden)
                        }
                    }
                    .listStyle(.inset)
                }
            }
            .frame(minWidth: 360, idealWidth: 450)

            if isStory {
                if let selectedBlock {
                    ActivityBlockDetailView(
                        block: selectedBlock,
                        model: model,
                        onDeleteBlock: { pendingDeleteBlock = selectedBlock },
                        onDeleteEvent: { pendingDelete = $0 }
                    )
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    ContentUnavailableView(
                        "Select a Time Block",
                        systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90",
                        description: Text("Click any app block in your timeline to see the windows visited, what you typed, and screen snapshots.")
                    )
                    .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(nsColor: .windowBackgroundColor))
                }
            } else if let selected {
                EventDetailView(event: selected, model: model) {
                    pendingDelete = selected
                }
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView(
                    "Select a Record",
                    systemImage: isFilesOnly ? "doc.text.magnifyingglass" : "text.magnifyingglass",
                    description: Text("Choose any item from the list to inspect its full details and captured context.")
                )
                .frame(minWidth: 320, maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .windowBackgroundColor))
            }
        }
        .navigationTitle(isFilesOnly ? "File Activity" : "Timeline")
    }

    private func timelineFilterHeader(isFilesOnly: Bool) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                        .font(.callout)
                    TextField(
                        isFilesOnly ? "Search filenames or paths…" : "Search apps, windows, text, OCR…",
                        text: $model.search
                    )
                    .textFieldStyle(.plain)
                    if model.isLoadingJournal {
                        ProgressView().controlSize(.mini)
                    } else if !model.search.isEmpty {
                        Button {
                            model.search = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.1), lineWidth: 1)
                )

                Toggle(isOn: $model.showAllDates) {
                    Text("All Dates")
                        .font(.caption.weight(.medium))
                }
                .toggleStyle(.button)
                .controlSize(.small)
                .help("Search across all recorded days")
            }

            if !isFilesOnly {
                HStack(spacing: 8) {
                    Picker("View", selection: $model.timelineMode) {
                        ForEach(TimelineMode.allCases) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 150)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            if model.timelineMode == .raw {
                                ForEach(EventKind.allCases) { kind in
                                    let active = model.timelineKinds.contains(kind)
                                    Button {
                                        model.toggleTimelineKind(kind)
                                    } label: {
                                        HStack(spacing: 4) {
                                            Image(systemName: kind.icon)
                                                .font(.system(size: 10, weight: .semibold))
                                            Text(kind.shortTitle)
                                                .font(.caption.weight(.medium))
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 4)
                                        .foregroundStyle(active ? .white : .secondary)
                                        .background(
                                            active ? AnyShapeStyle(kind.tint) : AnyShapeStyle(Color.primary.opacity(0.06)),
                                            in: Capsule()
                                        )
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
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }

                            if let appName = model.selectedAppFilterName ?? model.selectedAppFilter {
                                filterChip("App: \(appName)") {
                                    model.selectedAppFilter = nil
                                    model.selectedAppFilterName = nil
                                }
                            }

                            if let hour = model.selectedHourFilter {
                                filterChip(DurationFormatter.hourRange(hour)) {
                                    model.selectedHourFilter = nil
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func filterChip(_ title: String, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
            Button(action: onRemove) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(Color.accentColor)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(Color.accentColor.opacity(0.14), in: Capsule())
    }

    private func emptyTimelineState(isFilesOnly: Bool) -> some View {
        VStack(spacing: 12) {
            ContentUnavailableView(
                model.search.isEmpty ? (isFilesOnly ? "No File Activity" : "No Activity Recorded") : "No Matching Records",
                systemImage: model.search.isEmpty ? (isFilesOnly ? "folder.badge.questionmark" : "clock.arrow.circlepath") : "magnifyingglass",
                description: Text(emptyDescription(isFilesOnly: isFilesOnly))
            )
            HStack(spacing: 8) {
                if !model.search.isEmpty || model.selectedAppFilter != nil || model.selectedHourFilter != nil {
                    Button("Clear Filters") { model.clearTimelineFilters() }
                        .buttonStyle(.bordered)
                }
                if !model.showAllDates {
                    Button("Search All Dates") { model.showAllDates = true }
                        .buttonStyle(.bordered)
                }
                if isFilesOnly && !model.filesEnabled {
                    SettingsLink { Text("Enable File Activity") }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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

// MARK: - Timeline Row

struct TimelineRowView: View {
    let event: JournalEvent
    var isSelected: Bool = false

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            ZStack(alignment: .bottomTrailing) {
                if let change = event.fileChange {
                    FileIconView(path: change.path, isBatch: change.action == .batch, size: 28)
                } else {
                    AppIconView(bundleID: event.bundleID, appName: event.appName, size: 28)
                }

                if event.kind != .activity {
                    Circle()
                        .fill(event.kind.tint)
                        .frame(width: 9, height: 9)
                        .overlay(Circle().stroke(Color(nsColor: .controlBackgroundColor), lineWidth: 1.5))
                        .offset(x: 2, y: 2)
                }
            }
            .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: primaryTitle)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)

                    if let change = event.fileChange {
                        rowBadge(change.action.shortLabel, tint: change.action.tint)
                    } else if event.kind != .activity {
                        rowBadge(event.kind.shortTitle, tint: event.kind.tint)
                    }

                    Spacer(minLength: 4)

                    Text(event.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.85)) : AnyShapeStyle(.secondary))
                }

                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(verbatim: subtitleText)
                        .font(.caption)
                        .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.9)) : AnyShapeStyle(.secondary))
                        .lineLimit(event.kind == .edit || event.kind == .ocr ? 3 : 1)

                    Spacer(minLength: 4)

                    if event.kind == .activity && event.duration >= 1 {
                        Text(DurationFormatter.compact(event.duration))
                            .font(.caption2.weight(.medium).monospacedDigit())
                            .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.9)) : AnyShapeStyle(.secondary))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                isSelected ? Color.white.opacity(0.18) : Color.primary.opacity(0.06),
                                in: Capsule()
                            )
                    } else if let change = event.fileChange, change.notifications > 1 {
                        Text("×\(change.notifications)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(isSelected ? AnyShapeStyle(.white.opacity(0.75)) : AnyShapeStyle(.tertiary))
                    }
                }
            }
        }
        .padding(.vertical, 4)
    }

    private func rowBadge(_ text: String, tint: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(isSelected ? .white : tint)
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(isSelected ? Color.white.opacity(0.22) : tint.opacity(0.13), in: Capsule())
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
