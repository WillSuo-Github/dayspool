import Charts
import SwiftUI

struct OverviewView: View {
    let model: DaySpoolModel
    @State private var hoveredHour: Int?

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

                if !model.accessibilityGranted {
                    permissionBanner
                }

                if summary.totalEventCount == 0 && !model.isLoadingSummary {
                    emptyDayCard
                } else {
                    kpiGrid
                    if model.selectedDayBreakdown.totalSeconds > 0 {
                        tagBreakdownCard
                    }
                    hourlyRhythmCard
                    bottomColumns
                }
            }
            .padding(24)
            .frame(maxWidth: 1180, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Overview")
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.selectedDate.formatted(.dateTime.weekday(.wide).month(.wide).day().year()))
                    .font(.title2.weight(.semibold))
                if model.isViewingToday {
                    if let live = model.liveSession, model.isRecording {
                        HStack(spacing: 6) {
                            PulsingDot(color: .green, active: true)
                            Text("Tracking \(live.appName)")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(.secondary)
                            if !live.window.isEmpty {
                                Text("· \(live.window)")
                                    .font(.callout)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                        }
                    } else {
                        Text(model.isRecording ? "Recording active · switch to any app to capture" : "Recording paused")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Recorded activity summary")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if model.isLoadingSummary {
                ProgressView()
                    .controlSize(.small)
            }
            Button {
                model.jumpToTimeline()
            } label: {
                Label("Open Timeline", systemImage: "list.bullet.rectangle")
            }
            .buttonStyle(.bordered)
        }
    }

    private var permissionBanner: some View {
        SurfaceCard(padding: 14, cornerRadius: 12) {
            HStack(spacing: 12) {
                Image(systemName: "hand.raised.circle.fill")
                    .font(.title2)
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(AccessibilityReader.permissionName) permission needed for window titles & text")
                        .font(.subheadline.weight(.semibold))
                    Text("App switching is still recorded, but granting access unlocks window titles, text edits, and richer AI summaries.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Grant Access") { model.requestAccessibility() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                Button("Open Settings") { model.openAccessibilitySettings() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
        }
    }

    private var emptyDayCard: some View {
        SurfaceCard(padding: 36, cornerRadius: 14) {
            VStack(spacing: 14) {
                Image(systemName: "clock.badge.questionmark")
                    .font(.system(size: 38))
                    .foregroundStyle(.secondary)
                Text("No recorded activity on \(model.selectedDayLabel)")
                    .font(.title3.weight(.semibold))
                Text(model.isViewingToday
                     ? "Switch to another app while recording is enabled to start building today's timeline."
                     : "DaySpool didn't record any events on this date.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
                if let recentDay = model.activeDays.first(where: { !model.localCalendar.isDate($0, inSameDayAs: model.selectedDate) }) {
                    Button {
                        model.selectedDate = recentDay
                    } label: {
                        Label("Jump to \(recentDay.formatted(.dateTime.month(.abbreviated).day().year()))", systemImage: "arrow.uturn.backward.circle")
                    }
                    .buttonStyle(.borderedProminent)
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
            metricCard(
                title: "Active Time",
                value: DurationFormatter.compact(summary.totalActiveSeconds),
                subtitle: "\(summary.activityCount) sessions · \(summary.appUsage.count) apps",
                icon: "clock.fill",
                tint: EventKind.activity.tint
            )

            SurfaceCard(padding: 15) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Top App")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer()
                        if let topApp {
                            AppIconView(bundleID: topApp.bundleID, appName: topApp.appName, size: 20)
                        } else {
                            Image(systemName: "app.dashed")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text(topApp?.appName ?? "—")
                        .font(.title3.weight(.semibold))
                        .lineLimit(1)
                    if let topApp, summary.totalActiveSeconds > 0 {
                        let pct = Int((topApp.duration / summary.totalActiveSeconds * 100).rounded())
                        Text("\(DurationFormatter.compact(topApp.duration)) · \(pct)% of active time")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No app sessions yet")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                model.jumpToTimeline(kinds: [.edit, .ocr])
            } label: {
                metricCard(
                    title: "Captured Context",
                    value: "\(contextCount)",
                    subtitle: "\(summary.editCount) text edits · \(summary.ocrCount) OCR",
                    icon: "text.viewfinder",
                    tint: EventKind.edit.tint
                )
            }
            .buttonStyle(.plain)

            Button {
                model.activeSection = .files
            } label: {
                metricCard(
                    title: "File Changes",
                    value: "\(summary.fileCount)",
                    subtitle: model.filesEnabled ? "File monitor active" : "File monitor paused",
                    icon: "doc.badge.clock",
                    tint: EventKind.file.tint
                )
            }
            .buttonStyle(.plain)
        }
    }

    private func metricCard(title: String, value: String, subtitle: String, icon: String, tint: Color) -> some View {
        SurfaceCard(padding: 15) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: icon)
                        .font(.subheadline)
                        .foregroundStyle(tint)
                }
                Text(value)
                    .font(.title2.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Time by Tag Breakdown Card

    private var tagBreakdownCard: some View {
        let breakdown = model.selectedDayBreakdown
        return SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Time by Tag")
                            .font(.headline)
                        Text("Exact SQLite duration across your configured tags (\(breakdown.classifiedPercentage)% classified)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if !model.clarifications.isEmpty {
                        Button {
                            model.activeSection = .assistant
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "questionmark.circle.fill")
                                    .font(.caption2)
                                Text("\(model.clarifications.count) needs tagging")
                                    .font(.caption.weight(.semibold))
                                Image(systemName: "chevron.right")
                                    .font(.caption2)
                            }
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }

                // Proportional stacked bar
                GeometryReader { geo in
                    HStack(spacing: 2) {
                        ForEach(breakdown.tagSlices) { slice in
                            let frac = max(0.015, slice.seconds / max(1, breakdown.totalSeconds))
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(slice.color.gradient)
                                .frame(width: max(6, (geo.size.width - CGFloat(max(0, breakdown.tagSlices.count - 1) * 2)) * frac))
                                .help("\(slice.tagName): \(DurationFormatter.compact(slice.seconds))")
                        }
                    }
                }
                .frame(height: 10)

                // Tag pills with exact duration + percentage
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 8) {
                    ForEach(breakdown.tagSlices) { slice in
                        let pct = breakdown.totalSeconds > 0
                            ? Int((slice.seconds / breakdown.totalSeconds * 100).rounded())
                            : 0
                        HStack(spacing: 8) {
                            Circle()
                                .fill(slice.color)
                                .frame(width: 8, height: 8)
                            Text(slice.tagName)
                                .font(.callout.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            Text(DurationFormatter.compact(slice.seconds))
                                .font(.callout.weight(.semibold).monospacedDigit())
                            Text("\(pct)%")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 32, alignment: .trailing)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }

                // Top projects / windows strip
                if !breakdown.projectSlices.isEmpty {
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Top Projects & Windows")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(breakdown.projectSlices.prefix(8)) { proj in
                                    HStack(spacing: 6) {
                                        AppIconView(bundleID: proj.bundleID, appName: proj.appName, size: 15)
                                        Text(verbatim: proj.displayName)
                                            .font(.caption.weight(.medium))
                                            .lineLimit(1)
                                        if let tagName = proj.tagName {
                                            Text(tagName)
                                                .font(.caption2)
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(DurationFormatter.compact(proj.seconds))
                                            .font(.caption2.weight(.semibold).monospacedDigit())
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
        }
    }

    // MARK: - 24-Hour Activity Rhythm Chart

    private var hourlyRhythmCard: some View {
        let peakMinutes = max(15.0, (summary.hourlyActivity.map(\.activeMinutes).max() ?? 0).rounded(.up))
        let hoveredBucket = hoveredHour.flatMap { hour in summary.hourlyActivity.first { $0.hour == hour } }

        return SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Hourly Rhythm")
                            .font(.headline)
                        Text("Active minutes across 24 hours · click any bar to inspect that hour")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let bucket = hoveredBucket, bucket.activeSeconds > 0 {
                        HStack(spacing: 8) {
                            Text(DurationFormatter.hourRange(bucket.hour))
                                .font(.caption.weight(.semibold).monospacedDigit())
                            Text(DurationFormatter.compact(bucket.activeSeconds))
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(EventKind.activity.tint)
                            if let app = bucket.topAppName {
                                Text("· \(app)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                }

                Chart(summary.hourlyActivity) { bucket in
                    BarMark(
                        x: .value("Hour", bucket.hour),
                        y: .value("Minutes", bucket.activeMinutes)
                    )
                    .foregroundStyle(
                        hoveredHour == bucket.hour
                            ? EventKind.activity.tint
                            : (bucket.activeSeconds > 0 ? EventKind.activity.tint.opacity(0.72) : Color.secondary.opacity(0.12))
                    )
                    .cornerRadius(4)
                }
                .chartXScale(domain: -0.5...23.5)
                .chartYScale(domain: 0...min(60, max(peakMinutes, 10)))
                .chartXAxis {
                    AxisMarks(values: [0, 3, 6, 9, 12, 15, 18, 21]) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5, dash: [2, 3]))
                            .foregroundStyle(Color.secondary.opacity(0.2))
                        AxisValueLabel {
                            if let hour = value.as(Int.self) {
                                Text(String(format: "%02d:00", hour))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                        AxisGridLine(stroke: StrokeStyle(lineWidth: 0.5))
                            .foregroundStyle(Color.secondary.opacity(0.15))
                        AxisValueLabel {
                            if let mins = value.as(Double.self) {
                                Text("\(Int(mins))m")
                                    .font(.caption2.monospacedDigit())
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
                                        hoveredHour = hour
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
                .frame(height: 155)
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
                    .frame(width: 340)
            }
            VStack(spacing: 16) {
                appBreakdownCard
                dayReportsCard
            }
        }
    }

    private var appBreakdownCard: some View {
        let maxDuration = max(1, summary.appUsage.first?.duration ?? 1)
        return SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("App Breakdown")
                        .font(.headline)
                    Spacer()
                    Text("\(summary.appUsage.count) apps")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if summary.appUsage.isEmpty {
                    Text("No app sessions recorded on this day.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 12)
                } else {
                    VStack(spacing: 10) {
                        ForEach(summary.appUsage.prefix(12)) { app in
                            Button {
                                model.jumpToTimeline(appBundleID: app.bundleID, appName: app.appName)
                            } label: {
                                appUsageRow(app, maxDuration: maxDuration)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private func appUsageRow(_ app: AppUsageSummary, maxDuration: TimeInterval) -> some View {
        let ratio = max(0.03, min(1.0, app.duration / maxDuration))
        let pct = summary.totalActiveSeconds > 0 ? Int((app.duration / summary.totalActiveSeconds * 100).rounded()) : 0
        let accent = AppVisualCache.shared.accentColor(for: app.bundleID)

        return HStack(spacing: 12) {
            AppIconView(bundleID: app.bundleID, appName: app.appName, size: 28)

            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(app.appName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text("\(app.sessionCount) \(app.sessionCount == 1 ? "session" : "sessions")")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    Spacer()
                    Text(DurationFormatter.compact(app.duration))
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                    Text("\(pct)%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 34, alignment: .trailing)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Color.primary.opacity(0.06))
                        Capsule()
                            .fill(accent.gradient)
                            .frame(width: max(6, geo.size.width * ratio))
                    }
                }
                .frame(height: 6)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 6)
        .contentShape(Rectangle())
    }

    private var dayReportsCard: some View {
        let preferred = dayReports.first { $0.period.kind == .day } ?? dayReports.first
        return SurfaceCard(padding: 18) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Label("AI Highlights", systemImage: "sparkles")
                        .font(.headline)
                    Spacer()
                    if let preferred {
                        Button("View All") {
                            model.activeSection = .reports(preferred.period.kind)
                        }
                        .buttonStyle(.link)
                        .font(.caption)
                    }
                }

                if let preferred, let content = preferred.content, !content.items.isEmpty {
                    HStack(spacing: 8) {
                        Text(preferred.period.label)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        if let stats = content.budgetStats, stats.wasTruncated {
                            StatusPill(
                                text: "Over \(max(1, stats.budgetBytes / 1024)) KB Budget · May Omit Info",
                                icon: "exclamationmark.triangle.fill",
                                tint: .orange
                            )
                        }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(content.items.prefix(5).enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    StatusPill(text: item.status.title, icon: item.status.icon, tint: item.status.tint)
                                    Text(item.project)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                }
                                Text(item.update)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(model.codexEnabled
                             ? "No AI summary generated for this day yet."
                             : "Enable an AI provider (Codex CLI, Claude CLI, agy CLI, OpenAI, Anthropic, Gemini, or local Ollama) in Settings to generate rich daily and weekly reports.")
                            .font(.callout)
                            .foregroundStyle(.secondary)

                        if model.codexEnabled {
                            HStack(spacing: 8) {
                                Button {
                                    model.generateManualDayReport(for: model.selectedDate)
                                    model.activeSection = .reports(.day)
                                } label: {
                                    Label(model.generating ? "Generating…" : "Summarize Day", systemImage: "sparkles")
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(model.generating || !model.isProviderReady)
                            }
                        } else {
                            SettingsLink {
                                Label("Configure AI Provider", systemImage: "gear")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
        }
    }
}
