import AppKit
import SwiftUI

@main
struct DaySpoolApp: App {
    @NSApplicationDelegateAdaptor(DaySpoolDelegate.self) private var delegate
    @State private var model = DaySpoolModel()

    var body: some Scene {
        Window("DaySpool", id: "journal") {
            MainWindowHost(model: model, delegate: delegate)
                .frame(minWidth: 860, minHeight: 560)
        }
        .defaultSize(width: 1140, height: 740)

        MenuBarExtra {
            MenuBarPopoverView(model: model)
        } label: {
            MenuBarLabelView(model: model, delegate: delegate)
        }
        .menuBarExtraStyle(.window)

        Settings {
            PreferencesView(model: model)
        }
    }
}

private struct MainWindowHost: View {
    let model: DaySpoolModel
    let delegate: DaySpoolDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        JournalView(model: model)
            .onAppear {
                delegate.model = model
                delegate.openMainWindow = { openWindow(id: "journal") }
            }
    }
}

private struct MenuBarLabelView: View {
    let model: DaySpoolModel
    let delegate: DaySpoolDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Image(nsImage: MenuBarIcon.image(isRecording: model.isRecording))
            .accessibilityLabel(model.isRecording ? "DaySpool recording" : "DaySpool paused")
            .onAppear {
                delegate.model = model
                delegate.openMainWindow = { openWindow(id: "journal") }
            }
    }
}

@MainActor
enum MenuBarIcon {
    private static let recordingImage = makeImage(paused: false)
    private static let pausedImage = makeImage(paused: true)

    static func image(isRecording: Bool) -> NSImage {
        isRecording ? recordingImage : pausedImage
    }

    private static func makeImage(paused: Bool) -> NSImage {
        let size = NSSize(width: 20, height: 18)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }

            // Exact-tangent geometric unwinding spool + center spindle dot
            let cx: CGFloat = 8.4
            let r1: CGFloat = 5.9
            let step: CGFloat = 1.65
            let r2 = r1 - step
            let r3 = r2 - step
            let cy1: CGFloat = 9.0
            let cy2: CGFloat = cy1 + step

            ctx.saveGState()
            if paused {
                ctx.setAlpha(0.45)
            }
            ctx.setStrokeColor(CGColor(gray: 0, alpha: 1))
            ctx.setLineWidth(1.75)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)

            let path = CGMutablePath()
            if paused {
                path.move(to: CGPoint(x: cx + 1.0, y: cy1 - r1))
                path.addLine(to: CGPoint(x: cx, y: cy1 - r1))
            } else {
                path.move(to: CGPoint(x: 17.6, y: cy1 - r1))
                path.addLine(to: CGPoint(x: cx, y: cy1 - r1))
            }
            path.addArc(center: CGPoint(x: cx, y: cy1), radius: r1, startAngle: -.pi / 2, endAngle: .pi / 2, clockwise: true)
            path.addArc(center: CGPoint(x: cx, y: cy2), radius: r2, startAngle: .pi / 2, endAngle: -.pi / 2, clockwise: true)
            path.addArc(center: CGPoint(x: cx, y: cy1), radius: r3, startAngle: -.pi / 2, endAngle: .pi * 0.62, clockwise: true)

            ctx.addPath(path)
            ctx.strokePath()

            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            let dotR: CGFloat = 1.15
            let dotY = cy1 + 0.45
            ctx.fillEllipse(in: CGRect(x: cx - dotR, y: dotY - dotR, width: dotR * 2, height: dotR * 2))
            ctx.restoreGState()

            if paused {
                ctx.setFillColor(CGColor(gray: 0, alpha: 1))
                let yBottom = cy1 - r1 - 0.875
                ctx.addPath(CGPath(roundedRect: CGRect(x: 13.8, y: yBottom, width: 1.75, height: 5.4), cornerWidth: 0.85, cornerHeight: 0.85, transform: nil))
                ctx.addPath(CGPath(roundedRect: CGRect(x: 16.9, y: yBottom, width: 1.75, height: 5.4), cornerWidth: 0.85, cornerHeight: 0.85, transform: nil))
                ctx.fillPath()
            }

            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = paused ? "DaySpool paused" : "DaySpool recording"
        return image
    }
}

@MainActor
final class DaySpoolDelegate: NSObject, NSApplicationDelegate {
    weak var model: DaySpoolModel?
    var openMainWindow: (() -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if let window = sender.windows.first(where: { $0.identifier?.rawValue == "journal" }) {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(self)
                return true
            }
            openMainWindow?()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        model?.pauseForTermination()
    }
}

struct MenuBarPopoverView: View {
    let model: DaySpoolModel
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header + Status
            HStack(spacing: 10) {
                PulsingDot(
                    color: !model.accepted ? .secondary : (model.isRecording ? .green : .orange),
                    active: model.isRecording
                )
                VStack(alignment: .leading, spacing: 1) {
                    Text("DaySpool")
                        .font(.headline)
                    Text(!model.accepted ? "Setup required" : (model.isRecording ? "Recording activity" : "Recording paused"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if model.accepted {
                    if model.isRecording {
                        Button {
                            model.togglePause()
                        } label: {
                            Label("Pause", systemImage: "pause.fill")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Button {
                            model.togglePause()
                        } label: {
                            Label("Resume", systemImage: "play.fill")
                                .font(.caption.weight(.medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .controlSize(.small)
                    }
                }
            }

            // Live Tracking Pill
            if let live = model.liveSession, model.isRecording {
                HStack(spacing: 9) {
                    AppIconView(bundleID: live.bundleID, appName: live.appName, size: 24)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(live.appName)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        if !live.window.isEmpty {
                            Text(live.window)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Text("Live")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.green.opacity(0.14), in: Capsule())
                }
                .padding(9)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            }

            // Today At a Glance
            if model.accepted {
                let today = model.todaySummary
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("Today")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text(DurationFormatter.compact(today.totalActiveSeconds))
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                    }

                    if today.appUsage.isEmpty {
                        Text("No app sessions recorded yet today.")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    } else {
                        let maxDur = max(1, today.appUsage.first?.duration ?? 1)
                        VStack(spacing: 7) {
                            ForEach(today.appUsage.prefix(4)) { app in
                                HStack(spacing: 8) {
                                    AppIconView(bundleID: app.bundleID, appName: app.appName, size: 18)
                                    Text(app.appName)
                                        .font(.caption)
                                        .lineLimit(1)
                                    Spacer()
                                    GeometryReader { geo in
                                        Capsule()
                                            .fill(AppVisualCache.shared.accentColor(for: app.bundleID).opacity(0.75))
                                            .frame(width: max(4, geo.size.width * min(1, app.duration / maxDur)))
                                    }
                                    .frame(width: 56, height: 5)
                                    Text(DurationFormatter.compact(app.duration))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                        .frame(width: 44, alignment: .trailing)
                                }
                            }
                        }
                    }
                }
                .padding(11)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                )
            }

            Divider()

            // Quick Actions
            VStack(spacing: 2) {
                MenuBarActionRow("Open DaySpool", icon: "macwindow") {
                    openMainWindow()
                }

                if model.codexEnabled {
                    MenuBarActionRow(model.generating ? "Generating Report…" : "Summarize Today", icon: "sparkles") {
                        model.generateManualDayReport(for: Date())
                    }
                    .disabled(model.generating || !model.isProviderReady)
                }

                HStack(spacing: 4) {
                    MenuBarActionRow("Settings…", icon: "gearshape") {
                        openSettingsWindow()
                    }

                    MenuBarIconButton(icon: "power", label: "Quit DaySpool", help: "Quit DaySpool (⌘Q)", destructive: true) {
                        NSApp.terminate(nil)
                    }
                    .keyboardShortcut("q")
                }
            }
        }
        .padding(14)
        .frame(width: 310)
    }

    private func openMainWindow() {
        openWindow(id: "journal")
        dismiss()
        activateAndFront { $0.identifier?.rawValue == "journal" }
    }

    private func openSettingsWindow() {
        openSettings()
        dismiss()
        activateAndFront { window in
            let id = window.identifier?.rawValue ?? ""
            return id.localizedCaseInsensitiveContains("settings") ||
                window.title.localizedCaseInsensitiveContains("Settings")
        }
    }

    private func activateAndFront(matching predicate: @escaping (NSWindow) -> Bool) {
        let focus = {
            NSApp.activate(ignoringOtherApps: true)
            if let window = NSApp.windows.first(where: predicate) {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.orderFrontRegardless()
                window.makeKeyAndOrderFront(nil)
            }
        }
        // Run after MenuBarExtra's popover panel resigns so macOS does not return focus to the previous app.
        DispatchQueue.main.async(execute: focus)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: focus)
    }
}

private struct MenuBarActionRow: View {
    let title: String
    let icon: String
    let action: () -> Void
    @State private var isHovered = false

    init(_ title: String, icon: String, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .frame(width: 16)
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.callout)
                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(isHovered ? Color.primary.opacity(0.08) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

private struct MenuBarIconButton: View {
    let icon: String
    let label: String
    let help: String
    var destructive = false
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.callout.weight(.medium))
                .foregroundStyle(isHovered && destructive ? .red : .secondary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isHovered ? (destructive ? Color.red.opacity(0.12) : Color.primary.opacity(0.08)) : .clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(help)
        .onHover { isHovered = $0 }
    }
}
