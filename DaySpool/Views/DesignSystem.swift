import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Formatting Helpers

enum DurationFormatter {
    static func compact(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded())
        if total == 0 { return "0s" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        if minutes > 0 {
            return secs > 0 && minutes < 10 ? "\(minutes)m \(secs)s" : "\(minutes)m"
        }
        return "\(secs)s"
    }

    static func detailed(_ seconds: TimeInterval) -> String {
        let total = Int(max(0, seconds).rounded())
        if total == 0 { return "Under 1s" }
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        var parts: [String] = []
        if hours > 0 { parts.append("\(hours)h") }
        if minutes > 0 { parts.append("\(minutes)m") }
        if secs > 0 || parts.isEmpty { parts.append("\(secs)s") }
        return parts.joined(separator: " ")
    }

    static func byteCount(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func hourRange(_ hour: Int) -> String {
        let next = (hour + 1) % 24
        return String(format: "%02d:00 – %02d:00", hour, next)
    }
}

// MARK: - App & File Icon Cache + Accent Palette

@MainActor
final class AppVisualCache {
    static let shared = AppVisualCache()

    private var appIcons: [String: NSImage] = [:]
    private var missingBundles: Set<String> = []
    private var fileTypeIcons: [String: NSImage] = [:]

    private static let palette: [Color] = [
        Color(red: 0.25, green: 0.47, blue: 0.96), // Cobalt Blue
        Color(red: 0.45, green: 0.36, blue: 0.94), // Indigo Violet
        Color(red: 0.09, green: 0.64, blue: 0.56), // Teal
        Color(red: 0.92, green: 0.46, blue: 0.18), // Warm Orange
        Color(red: 0.85, green: 0.27, blue: 0.48), // Rose
        Color(red: 0.16, green: 0.66, blue: 0.35), // Emerald
        Color(red: 0.12, green: 0.58, blue: 0.82), // Sky
        Color(red: 0.64, green: 0.34, blue: 0.88)  // Purple
    ]

    func icon(forBundleID bundleID: String) -> NSImage? {
        guard !bundleID.isEmpty, bundleID != "local.files" else { return nil }
        if let cached = appIcons[bundleID] { return cached }
        if missingBundles.contains(bundleID) { return nil }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            appIcons[bundleID] = icon
            return icon
        }
        missingBundles.insert(bundleID)
        return nil
    }

    func fileIcon(forPath path: String?, isBatch: Bool = false) -> NSImage {
        if isBatch {
            let key = "__folder__"
            if let cached = fileTypeIcons[key] { return cached }
            let icon = NSWorkspace.shared.icon(for: .folder)
            fileTypeIcons[key] = icon
            return icon
        }
        let ext = ((path ?? "") as NSString).pathExtension.lowercased()
        let key = ext.isEmpty ? "__generic__" : ext
        if let cached = fileTypeIcons[key] { return cached }
        let type = ext.isEmpty ? UTType.data : (UTType(filenameExtension: ext) ?? .data)
        let icon = NSWorkspace.shared.icon(for: type)
        fileTypeIcons[key] = icon
        return icon
    }

    func accentColor(for key: String) -> Color {
        var hash = 5381
        for byte in key.utf8 {
            hash = ((hash << 5) &+ hash) &+ Int(byte)
        }
        return Self.palette[abs(hash) % Self.palette.count]
    }
}

// MARK: - Semantic Styling Extensions

extension EventKind {
    var tint: Color {
        switch self {
        case .activity: Color(red: 0.24, green: 0.48, blue: 0.95)
        case .edit: Color(red: 0.13, green: 0.66, blue: 0.42)
        case .ocr: Color(red: 0.90, green: 0.50, blue: 0.14)
        case .file: Color(red: 0.53, green: 0.38, blue: 0.92)
        }
    }
}

extension FileChange.Action {
    var shortLabel: String {
        switch self {
        case .appeared: "Created"
        case .modified: "Modified"
        case .removed: "Removed"
        case .renamedOrMoved: "Moved"
        case .changed: "Changed"
        case .batch: "Batch"
        case .incomplete: "Burst Gap"
        }
    }

    var icon: String {
        switch self {
        case .appeared: "plus.circle.fill"
        case .modified: "pencil.circle.fill"
        case .removed: "minus.circle.fill"
        case .renamedOrMoved: "arrow.right.circle.fill"
        case .changed: "circle.lefthalf.filled"
        case .batch: "square.stack.3d.up.fill"
        case .incomplete: "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .appeared: .green
        case .modified: .blue
        case .removed: .red
        case .renamedOrMoved: .purple
        case .changed: .teal
        case .batch: .indigo
        case .incomplete: .orange
        }
    }
}

extension ReportContent.Status {
    var tint: Color {
        switch self {
        case .completed: .green
        case .inProgress: .blue
        case .observed: .secondary
        case .blocked: .orange
        case .next: .purple
        }
    }

    var icon: String {
        switch self {
        case .completed: "checkmark.circle.fill"
        case .inProgress: "arrow.trianglehead.2.clockwise.rotate.90"
        case .observed: "eye.fill"
        case .blocked: "exclamationmark.octagon.fill"
        case .next: "arrow.forward.circle.fill"
        }
    }
}

extension ReportContent.Responsibility {
    var tint: Color {
        switch self {
        case .personalDirect: .blue
        case .personalDelegated: .indigo
        case .personalDecision: .purple
        case .teamWork: .teal
        case .observed: .secondary
        case .background: .secondary
        case .unknown: .secondary
        }
    }

    var icon: String {
        switch self {
        case .personalDirect: "person.fill"
        case .personalDelegated: "sparkles"
        case .personalDecision: "checkmark.seal.fill"
        case .teamWork: "person.3.fill"
        case .observed: "eye.fill"
        case .background: "circle.dotted"
        case .unknown: "questionmark.circle"
        }
    }
}

extension ReportContent.Category {
    var tint: Color {
        switch self {
        case .work: Color(red: 0.14, green: 0.45, blue: 0.88)
        case .personal: Color(red: 0.09, green: 0.62, blue: 0.52)
        case .other: .secondary
        }
    }

    var icon: String {
        switch self {
        case .work: "briefcase.fill"
        case .personal: "house.fill"
        case .other: "tag"
        }
    }
}

enum TagPalette {
    static func color(for name: String) -> Color {
        switch name.lowercased() {
        case "blue": Color(red: 0.32, green: 0.54, blue: 0.88)
        case "indigo": Color(red: 0.50, green: 0.45, blue: 0.85)
        case "teal": Color(red: 0.24, green: 0.66, blue: 0.60)
        case "orange": Color(red: 0.85, green: 0.55, blue: 0.28)
        case "green": Color(red: 0.30, green: 0.68, blue: 0.44)
        case "rose": Color(red: 0.80, green: 0.38, blue: 0.50)
        case "purple": Color(red: 0.64, green: 0.45, blue: 0.82)
        default: .secondary
        }
    }
}

extension ActivityTag {
    var color: Color { TagPalette.color(for: colorName) }
}

extension ReportContent.TagSlice {
    var color: Color { TagPalette.color(for: colorName) }
}

// MARK: - Reusable Native macOS Components

struct AppIconView: View {
    let bundleID: String
    let appName: String
    var size: CGFloat = 28

    var body: some View {
        if let image = AppVisualCache.shared.icon(forBundleID: bundleID) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: size, height: size)
                .clipShape(RoundedRectangle(cornerRadius: size * 0.22, style: .continuous))
        } else {
            let accent = AppVisualCache.shared.accentColor(for: bundleID.isEmpty ? appName : bundleID)
            let initial = String(appName.trimmingCharacters(in: .whitespaces).prefix(1)).uppercased()
            ZStack {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(accent.gradient)
                Text(initial.isEmpty ? "?" : initial)
                    .font(.system(size: size * 0.44, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: size, height: size)
        }
    }
}

struct FileIconView: View {
    let path: String?
    var isBatch: Bool = false
    var size: CGFloat = 28

    var body: some View {
        Image(nsImage: AppVisualCache.shared.fileIcon(forPath: path, isBatch: isBatch))
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: size, height: size)
    }
}

struct SurfaceCard<Content: View>: View {
    var padding: CGFloat = 16
    var cornerRadius: CGFloat = 12
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

struct StatusPill: View {
    let text: String
    var icon: String? = nil
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
            }
            Text(text)
                .font(.caption.weight(.medium))
                .lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.12), in: Capsule())
    }
}

struct PulsingDot: View {
    let color: Color
    var active: Bool = true
    @State private var pulsing = false

    var body: some View {
        ZStack {
            if active {
                Circle()
                    .fill(color.opacity(0.35))
                    .frame(width: 12, height: 12)
                    .scaleEffect(pulsing ? 1.35 : 0.75)
                    .opacity(pulsing ? 0.0 : 0.9)
                    .animation(.easeOut(duration: 1.6).repeatForever(autoreverses: false), value: pulsing)
            }
            Circle()
                .fill(color)
                .frame(width: 7, height: 7)
        }
        .frame(width: 14, height: 14)
        .onAppear { pulsing = active }
        .onChange(of: active) { _, newValue in pulsing = newValue }
    }
}

struct CopyButton: View {
    let text: String
    var label: String = "Copy"
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            withAnimation(.easeInOut(duration: 0.15)) { copied = true }
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(.easeInOut(duration: 0.15)) { copied = false }
            }
        } label: {
            Label(copied ? "Copied" : label, systemImage: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
    }
}
