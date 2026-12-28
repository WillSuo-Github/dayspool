import Charts
import SwiftUI

struct OverviewView: View {
    let model: DaySpoolModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var hoveredHour: Int?
    @State private var showEntrance = false

    private var summary: DaySummary { model.daySummary }

    private var dayReports: [StoredReport] {
        guard let interval = model.localCalendar.dateInterval(of: .day, for: model.selectedDate) else { return [] }
        return model.reportList.filter { report in
            report.state == .ready && report.period.start < interval.end && report.period.end > interval.start
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                headerSection
                    .staggeredCardEntrance(isShowing: showEntrance, index: 0, baseOffset: 12, offsetIncrement: 0, duration: 0.44, bounce: 0.16)

                if !model.accessibilityGranted {
                    permissionBanner
                        .staggeredCardEntrance(isShowing: showEntrance, index: 1)
                }

                if summary.totalEventCount == 0 && !model.isLoadingSummary {
                    emptyDayCard
                        .staggeredCardEntrance(isShowing: showEntrance, index: 1)
                } else {
                    kpiGrid

                    if model.selectedDayBreakdown.totalSeconds > 0 {
                        tagBreakdownCard
                            .staggeredCardEntrance(isShowing: showEntrance, index: 3)
                    }

                    hourlyRhythmCard
                        .staggeredCardEntrance(isShowing: showEntrance, index: 4)

                    bottomColumns
                        .staggeredCardEntrance(isShowing: showEntrance, index: 5)
                }
            }
            .padding(.horizontal, 26)
            .padding(.vertical, 22)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(DaySpoolPalette.canvasBackground(for: colorScheme).ignoresSafeArea())
        .navigationTitle("Overview")
        .task {
            guard !showEntrance else { return }
            try? await Task.sleep(for: .milliseconds(45))
            guard !Task.isCancelled else { return }
            showEntrance = true
        }
    }

    // MARK: - Editorial Header

    private var headerSection: some View {
        HStack(alignment: .bottom, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text(model.isViewingToday ? (model.isRecording ? "TODAY · LIVE" : "TODAY · PAUSED") : "DAILY ARCHIVE")
                    .font(.dayspool(size: 10.5, weight: .semibold))
                    .tracking(1.3)
                    .foregroundStyle(.secondary)

                Text(model.selectedDate.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
                    .font(.dayspool(size: 26, weight: .bold))
                    .tracking(-0.6)
                    .foregroundStyle(.primary)

                if model.isViewingToday {
                    if let live = model.liveSession, model.isRecording {
                        HStack(spacing: 6) {
                            PulsingDot(color: DaySpoolPalette.recordingEmerald, active: true)
                            Text("Tracking \(live.appName)")
                                .font(.dayspool(size: 12.5, weight: .medium))
                                .foregroundStyle(.secondary)
                            if !live.window.isEmpty {
                                Text("· \(live.window)")
                                    .font(.dayspool(size: 12.5))
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        Text(model.isRecording ? "Recording active · switch to any app to capture" : "Recording paused")
                            .font(.dayspool(size: 12.5))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Recorded activity & time distribution")
                        .font(.dayspool(size: 12.5))
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 12)

            if model.isLoadingSummary {
                ProgressView()
                    .controlSize(.small)
                    .padding(.trailing, 4)
            }

            Button {
                withAnimation(DaySpoolMotion.stateChange) {
                    model.jumpToTimeline()
                }
            } label: {
                Label("Open Timeline", systemImage: "list.bullet.rectangle")
            }
            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
            .controlSize(.small)
        }
    }

    private var permissionBanner: some View {
        SurfaceCard(padding: 15, cornerRadius: DaySpoolRadius.card) {
            HStack(spacing: 13) {
                DaySpoolIconTile(
                    systemImage: "hand.raised",
                    tint: DaySpoolPalette.warmAmber,
                    size: .regular,
                    usesSemanticTint: true
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(AccessibilityReader.permissionName) permission needed for window titles & text")
                        .font(.dayspool(size: 13, weight: .semibold))
                    Text("App switching is still recorded, but granting access unlocks window titles, text edits, and richer AI summaries.")
                        .font(.dayspool(size: 12))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Button("Grant Access") { model.requestAccessibility() }
                    .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                    .controlSize(.small)
                Button("Open Settings") { model.openAccessibilitySettings() }
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.small)
            }
        }
    }

    private var emptyDayCard: some View {
        SurfaceCard(padding: 40, cornerRadius: DaySpoolRadius.panel) {
            VStack(spacing: 14) {
                DaySpoolIconTile(systemImage: "clock", size: .large)
                Text("No recorded activity on \(model.selectedDayLabel)")
                    .font(.dayspool(size: 17, weight: .semibold))
                    .tracking(-0.2)
                Text(model.isViewingToday
                     ? "Switch to another app while recording is enabled to start building today’s timeline."
                     : "DaySpool didn’t record any events on this date.")
                    .font(.dayspool(size: 13))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 400)
                if let recentDay = model.activeDays.first(where: { !model.localCalendar.isDate($0, inSameDayAs: model.selectedDate) }) {
                    Button {
                        withAnimation(DaySpoolMotion.stateChange) {
                            model.selectedDate = recentDay
                        }
                    } label: {
                        Label("Jump to \(recentDay.formatted(.dateTime.month(.abbreviated).day().year()))", systemImage: "arrow.uturn.backward")
                    }
                    .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                    .controlSize(.regular)
                    .padding(.top, 4)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - KPI Cards

    private var kpiGrid: some View {
        let topApp = summary.appUsage.first
        let contextCount = summary.editCount + summary.ocrCount
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 200, maximum: 320), spacing: 14)], spacing: 14) {
            OverviewKPICard(
                title: "ACTIVE TIME",
                value: DurationFormatter.compact(summary.totalActiveSeconds),
                subtitle: "\(summary.activityCount) sessions · \(summary.appUsage.count) apps",
                icon: "clock",
                action: nil
            )
            .staggeredCardEntrance(isShowing: showEntrance, index: 1, baseOffset: 16, offsetIncrement: 10, delayStep: 0.03)

            OverviewTopAppCard(topApp: topApp, totalActiveSeconds: summary.totalActiveSeconds) {
                if let topApp {
                    model.jumpToTimeline(appBundleID: topApp.bundleID, appName: topApp.appName)
                }
            }
            .staggeredCardEntrance(isShowing: showEntrance, index: 2, baseOffset: 16, offsetIncrement: 10, delayStep: 0.03)

            OverviewKPICard(
                title: "CAPTURED CONTEXT",
                value: "\(contextCount)",
                subtitle: "\(summary.editCount) text edits · \(summary.ocrCount) OCR",
                icon: "text.viewfinder"
            ) {
                model.jumpToTimeline(kinds: [.edit, .ocr])
            }
            .staggeredCardEntrance(isShowing: showEntrance, index: 3, baseOffset: 16, offsetIncrement: 10, delayStep: 0.03)

            OverviewKPICard(
                title: "FILE CHANGES",
                value: "\(summary.fileCount)",
                subtitle: model.filesEnabled ? "File monitor active" : "File monitor paused",
                icon: "doc.badge.clock"
            ) {
                model.activeSection = .files
            }
            .staggeredCardEntrance(isShowing: showEntrance, index: 4, baseOffset: 16, offsetIncrement: 10, delayStep: 0.03)
        }
    }

    // MARK: - Time by Tag Breakdown Card

    private var tagBreakdownCard: some View {
        let breakdown = model.selectedDayBreakdown
        return SurfaceCard(padding: 20, cornerRadius: DaySpoolRadius.panel) {
            VStack(alignment: .leading, spacing: 16) {
                DaySpoolSectionHeader(
                    "Time by Tag",
                    subtitle: "Exact SQLite duration across your tags · \(breakdown.classifiedPercentage)% classified"
                ) {
                    if !model.clarifications.isEmpty {
                        Button {
                            withAnimation(DaySpoolMotion.stateChange) {
                                model.activeSection = .assistant
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Circle()
                                    .fill(DaySpoolPalette.warmAmber)
                                    .frame(width: 6, height: 6)
                                Text("\(model.clarifications.count) needs tagging")
                                    .font(.dayspool(size: 11.5, weight: .semibold))
                                Image(systemName: "chevron.right")
                                    .font(.dayspool(size: 9.5, weight: .semibold))
                            }
                            .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4.5)
                            .background(
                                DaySpoolPalette.warmAmber.opacity(colorScheme == .dark ? 0.15 : 0.10),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule().strokeBorder(DaySpoolPalette.warmAmber.opacity(0.28), lineWidth: DaySpoolRadius.hairline)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Proportional stacked bar
                GeometryReader { geo in
                    let totalGap = CGFloat(max(0, breakdown.tagSlices.count - 1) * 3)
                    let usableWidth = max(1, geo.size.width - totalGap)
                    HStack(spacing: 3) {
                        ForEach(breakdown.tagSlices) { slice in
                            let frac = max(0.015, slice.seconds / max(1, breakdown.totalSeconds))
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(slice.color.opacity(colorScheme == .dark ? 0.88 : 0.85))
                                .frame(width: max(6, usableWidth * frac))
                                .help("\(slice.tagName): \(DurationFormatter.compact(slice.seconds))")
                        }
                    }
                }
                .frame(height: 9)
                .animation(DaySpoolMotion.stateChange, value: breakdown.totalSeconds)

                // Tag grid
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 8) {
                    ForEach(breakdown.tagSlices) { slice in
                        let pct = breakdown.totalSeconds > 0
                            ? Int((slice.seconds / breakdown.totalSeconds * 100).rounded())
                            : 0
                        HStack(spacing: 8) {
                            Circle()
                                .fill(slice.color)
                                .frame(width: 7, height: 7)
                            Text(slice.tagName)
                                .font(.dayspool(size: 12.5, weight: .medium))
                                .lineLimit(1)
                                .layoutPriority(1)
                            Spacer(minLength: 6)
                            Text(DurationFormatter.compact(slice.seconds))
                                .font(.dayspool(size: 12.5, weight: .semibold))
                                .monospacedDigit()
                                .contentTransition(.numericText())
                            Text("\(pct)%")
                                .font(.dayspool(size: 11))
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 30, alignment: .trailing)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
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

                // Top projects / windows strip
                if !breakdown.projectSlices.isEmpty {
                    Rectangle()
                        .fill(DaySpoolPalette.hairline(for: colorScheme))
                        .frame(height: 0.75)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("TOP PROJECTS & WINDOWS")
                            .font(.dayspool(size: 10, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(.secondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(breakdown.projectSlices.prefix(8)) { proj in
                                    HStack(spacing: 6) {
                                        AppIconView(bundleID: proj.bundleID, appName: proj.appName, size: 15)
                                        Text(verbatim: proj.displayName)
                                            .font(.dayspool(size: 11.5, weight: .medium))
                                            .lineLimit(1)
                                        if let tagName = proj.tagName {
                                            Text("· \(tagName)")
                                                .font(.dayspool(size: 11))
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(DurationFormatter.compact(proj.seconds))
                                            .font(.dayspool(size: 11, weight: .semibold))
                                            .monospacedDigit()
                                            .foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
                                    .overlay {
                                        Capsule().strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - 24-Hour Activity Rhythm Chart

    private var hourlyRhythmCard: some View {
        let peakMinutes = max(15.0, (summary.hourlyActivity.map(\.activeMinutes).max() ?? 0).rounded(.up))
        let hoveredBucket = hoveredHour.flatMap { hour in summary.hourlyActivity.first { $0.hour == hour } }

        return SurfaceCard(padding: 20, cornerRadius: DaySpoolRadius.panel) {
            VStack(alignment: .leading, spacing: 16) {
                DaySpoolSectionHeader(
                    "Hourly Rhythm",
                    subtitle: "Active minutes across 24 hours · click any bar to inspect"
                ) {
                    if let bucket = hoveredBucket, bucket.activeSeconds > 0 {
                        HStack(spacing: 7) {
                            Text(DurationFormatter.hourRange(bucket.hour))
                                .font(.dayspool(size: 11.5, weight: .semibold))
                                .monospacedDigit()
                            Text(DurationFormatter.compact(bucket.activeSeconds))
                                .font(.dayspool(size: 11.5, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(DaySpoolPalette.primaryInk(for: colorScheme))
                            if let app = bucket.topAppName {
                                Text("· \(app)")
                                    .font(.dayspool(size: 11.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 4.5)
                        .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                        }
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                }
                .animation(DaySpoolMotion.hover, value: hoveredHour)

                Chart(summary.hourlyActivity) { bucket in
                    BarMark(
                        x: .value("Hour", bucket.hour),
                        y: .value("Minutes", bucket.activeMinutes)
                    )
                    .foregroundStyle(
                        hoveredHour == bucket.hour
                            ? DaySpoolPalette.chartBarActive(for: colorScheme)
                            : (bucket.activeSeconds > 0
                                ? DaySpoolPalette.chartBarRest(for: colorScheme)
                                : DaySpoolPalette.subtleSurface(for: colorScheme))
                    )
                    .cornerRadius(4)
                }
                .chartXScale(domain: -0.5...23.5)
                .chartYScale(domain: 0...min(60, max(peakMinutes, 10)))
                .chartXAxis {
                    AxisMarks(values: [0, 3, 6, 9, 12, 15, 18, 21]) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                            .foregroundStyle(DaySpoolPalette.hairline(for: colorScheme))
                        AxisValueLabel {
                            if let hour = value.as(Int.self) {
                                Text(String(format: "%02d:00", hour))
                                    .font(.dayspool(size: 10.5))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(DaySpoolPalette.hairline(for: colorScheme))
                        AxisValueLabel {
                            if let mins = value.as(Double.self) {
                                Text("\(Int(mins))m")
                                    .font(.dayspool(size: 10.5))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Rectangle()
                            .fill(.clear)
                            .contentShape(Rectangle())
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    guard let plotFrame = proxy.plotFrame else { return }
                                    let x = location.x - geometry[plotFrame].origin.x
                                    if let value: Double = proxy.value(atX: x) {
                                        let hour = max(0, min(23, Int(value.rounded())))
                                        if hoveredHour != hour { hoveredHour = hour }
                                    }
                                case .ended:
                                    hoveredHour = nil
                                }
                            }
                            .onTapGesture { location in
                                guard let plotFrame = proxy.plotFrame else { return }
                                let x = location.x - geometry[plotFrame].origin.x
                                if let value: Double = proxy.value(atX: x) {
                                    let hour = max(0, min(23, Int(value.rounded())))
                                    model.jumpToTimeline(hour: hour)
                                }
                            }
                    }
                }
                .frame(height: 158)
            }
        }
    }

    // MARK: - Bottom Columns (App Breakdown + AI Summary)

    private var bottomColumns: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                appBreakdownCard
                    .frame(minWidth: 360, maxWidth: .infinity)
                dayReportsCard
                    .frame(width: 356)
            }
            VStack(spacing: 16) {
                appBreakdownCard
                dayReportsCard
            }
        }
    }

    private var appBreakdownCard: some View {
        let maxDuration = max(1, summary.appUsage.first?.duration ?? 1)
        return SurfaceCard(padding: 20, cornerRadius: DaySpoolRadius.panel) {
            VStack(alignment: .leading, spacing: 14) {
                DaySpoolSectionHeader("App Breakdown", count: summary.appUsage.count)

                if summary.appUsage.isEmpty {
                    Text("No app sessions recorded on this day.")
                        .font(.dayspool(size: 13))
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    VStack(spacing: 4) {
                        ForEach(summary.appUsage.prefix(12)) { app in
                            OverviewAppRow(
                                app: app,
                                maxDuration: maxDuration,
                                totalActiveSeconds: summary.totalActiveSeconds
                            ) {
                                model.jumpToTimeline(appBundleID: app.bundleID, appName: app.appName)
                            }
                        }
                    }
                }
            }
        }
    }

    private var dayReportsCard: some View {
        let preferred = dayReports.first { $0.period.kind == .day } ?? dayReports.first
        return SurfaceCard(padding: 20, cornerRadius: DaySpoolRadius.panel) {
            VStack(alignment: .leading, spacing: 14) {
                DaySpoolSectionHeader("AI Highlights") {
                    if let preferred {
                        Button("View All") {
                            withAnimation(DaySpoolMotion.stateChange) {
                                model.activeSection = .reports(preferred.period.kind)
                            }
                        }
                        .buttonStyle(.plain)
                        .font(.dayspool(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    }
                }

                if let preferred, let content = preferred.content, !content.items.isEmpty {
                    HStack(spacing: 8) {
                        Text(preferred.period.label)
                            .font(.dayspool(size: 11.5))
                            .foregroundStyle(.secondary)
                        if let stats = content.budgetStats, stats.wasTruncated {
                            StatusPill(
                                text: "Over \(max(1, stats.budgetBytes / 1024)) KB",
                                icon: "exclamationmark.triangle.fill",
                                tone: .warning
                            )
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(content.items.prefix(5).enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 5) {
                                HStack(spacing: 6) {
                                    Image(systemName: item.status.icon)
                                        .font(.dayspool(size: 10.5, weight: .semibold))
                                        .foregroundStyle(item.status == .blocked ? DaySpoolPalette.warningInk(for: colorScheme) : .secondary)
                                    Text(item.project)
                                        .font(.dayspool(size: 12.5, weight: .semibold))
                                        .lineLimit(1)
                                }
                                Text(item.update)
                                    .font(.dayspool(size: 12))
                                    .foregroundStyle(.secondary)
                                    .lineSpacing(2)
                                    .lineLimit(3)
                            }
                            .padding(11)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                DaySpoolPalette.subtleSurface(for: colorScheme),
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                            }
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(model.isProviderReady
                             ? "No AI summary generated for this day yet."
                             : "Configure an AI provider in Settings to generate daily and weekly reports.")
                            .font(.dayspool(size: 12.5))
                            .foregroundStyle(.secondary)
                            .lineSpacing(2)

                        if model.isProviderReady {
                            Button {
                                model.generateManualDayReport(for: model.selectedDate)
                                model.activeSection = .reports(.day)
                            } label: {
                                Label(model.generating ? "Generating…" : "Summarize Day", systemImage: "sparkles")
                            }
                            .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                            .controlSize(.small)
                            .disabled(model.generating)
                        } else {
                            SettingsLink {
                                Label("Configure AI Provider", systemImage: "gearshape")
                            }
                            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }
}

// MARK: - Editorial KPI & Interactive App Rows

private struct OverviewKPICard: View {
    let title: String
    let value: String
    let subtitle: String
    let icon: String
    let action: (() -> Void)?

    @State private var isHovered = false

    var body: some View {
        let card = VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(title)
                    .font(.dayspool(size: 10, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(.secondary)
                Spacer()
                DaySpoolIconTile(systemImage: icon, size: .compact)
            }
            Text(value)
                .font(.dayspool(size: 25, weight: .bold))
                .tracking(-0.5)
                .monospacedDigit()
                .contentTransition(.numericText())
                .lineLimit(1)
            Text(subtitle)
                .font(.dayspool(size: 11.5))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .daySpoolCardRim(isSelected: false, isHovered: isHovered && action != nil, cornerRadius: DaySpoolRadius.card)
        .daySpoolHoverLift(isHovered: isHovered && action != nil, scale: 1.012)
        .onHover { isHovered = $0 }

        if let action {
            Button(action: action) { card }
                .buttonStyle(.plain)
        } else {
            card
        }
    }
}

private struct OverviewTopAppCard: View {
    let topApp: AppUsageSummary?
    let totalActiveSeconds: TimeInterval
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let interactive = topApp != nil
        Button {
            if interactive { action() }
        } label: {
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("TOP APP")
                        .font(.dayspool(size: 10, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let topApp {
                        AppIconView(bundleID: topApp.bundleID, appName: topApp.appName, size: 22)
                    } else {
                        DaySpoolIconTile(systemImage: "app.dashed", size: .compact)
                    }
                }
                Text(topApp?.appName ?? "—")
                    .font(.dayspool(size: 20, weight: .bold))
                    .tracking(-0.4)
                    .lineLimit(1)
                    .frame(height: 30, alignment: .leading)
                if let topApp, totalActiveSeconds > 0 {
                    let pct = Int((topApp.duration / totalActiveSeconds * 100).rounded())
                    Text("\(DurationFormatter.compact(topApp.duration)) · \(pct)% of active time")
                        .font(.dayspool(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text("No app sessions yet")
                        .font(.dayspool(size: 11.5))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .daySpoolCardRim(isSelected: false, isHovered: isHovered && interactive, cornerRadius: DaySpoolRadius.card)
            .daySpoolHoverLift(isHovered: isHovered && interactive, scale: 1.012)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct OverviewAppRow: View {
    let app: AppUsageSummary
    let maxDuration: TimeInterval
    let totalActiveSeconds: TimeInterval
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var isHovered = false

    var body: some View {
        let ratio = max(0.03, min(1.0, app.duration / maxDuration))
        let pct = totalActiveSeconds > 0 ? Int((app.duration / totalActiveSeconds * 100).rounded()) : 0

        Button(action: action) {
            HStack(spacing: 12) {
                AppIconView(bundleID: app.bundleID, appName: app.appName, size: 28)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(app.appName)
                            .font(.dayspool(size: 13, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("\(app.sessionCount) \(app.sessionCount == 1 ? "session" : "sessions")")
                            .font(.dayspool(size: 11))
                            .foregroundStyle(.tertiary)
                        Spacer(minLength: 4)
                        Text(DurationFormatter.compact(app.duration))
                            .font(.dayspool(size: 12.5, weight: .semibold))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text("\(pct)%")
                            .font(.dayspool(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }

                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(DaySpoolPalette.subtleSurface(for: colorScheme))
                            Capsule()
                                .fill(
                                    isHovered
                                        ? DaySpoolPalette.primaryInk(for: colorScheme)
                                        : DaySpoolPalette.primaryInk(for: colorScheme).opacity(colorScheme == .dark ? 0.52 : 0.48)
                                )
                                .frame(width: max(6, geo.size.width * ratio))
                        }
                    }
                    .frame(height: 5.5)
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 9)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? DaySpoolPalette.subtleSurface(for: colorScheme) : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DaySpoolMotion.hover) { isHovered = hovering }
        }
    }
}
