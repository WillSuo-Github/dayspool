import AppKit
import Observation
import QuartzCore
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

// MARK: - Typography (SF Pro Rounded Editorial System)

enum DaySpoolTypography {
    static let appFontDesign: Font.Design = .rounded
}

extension Font {
    /// Fixed-size system font aligned with DaySpool's unified SF Pro Rounded typography.
    static func dayspool(
        size: CGFloat,
        weight: Font.Weight = .regular,
        design: Font.Design = DaySpoolTypography.appFontDesign
    ) -> Font {
        .system(size: size, weight: weight, design: design)
    }
}

extension View {
    func dayspoolAppTypography() -> some View {
        fontDesign(DaySpoolTypography.appFontDesign)
    }
}

// MARK: - Layout & Radius Tokens

enum DaySpoolRadius {
    static let card: CGFloat = 14
    static let panel: CGFloat = 16
    static let control: CGFloat = 10
    static let iconTile: CGFloat = 8
    static let compactIconTile: CGFloat = 6
    static let chip: CGFloat = 7
    static let hairline: CGFloat = 0.75
}

enum DaySpoolSpacing {
    static let xxs: CGFloat = 4
    static let xs: CGFloat = 8
    static let sm: CGFloat = 12
    static let md: CGFloat = 16
    static let lg: CGFloat = 20
    static let xl: CGFloat = 24
}

enum DaySpoolSidebarMetrics {
    static let outerHorizontalInset: CGFloat = 10
    static let rowHorizontalPadding: CGFloat = 10
    static let rowVerticalPadding: CGFloat = 6.5
    static let iconWidth: CGFloat = 16
    static let iconLabelSpacing: CGFloat = 9

    static func unselectedIconColor(for colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.66 : 0.56)
    }

    static func sectionHeaderColor(for colorScheme: ColorScheme) -> Color {
        Color.primary.opacity(colorScheme == .dark ? 0.48 : 0.44)
    }
}

// MARK: - Physics Motion System (Adapted from Vupilo)

enum DaySpoolMotion {
    static let hover = Animation.easeOut(duration: 0.16)
    static let press = Animation.spring(response: 0.24, dampingFraction: 0.78)
    static let stateChange = Animation.spring(response: 0.30, dampingFraction: 0.84)
    static let segmented = Animation.spring(duration: 0.28, bounce: 0.0)
    static let toastEnter = Animation.spring(response: 0.34, dampingFraction: 0.82)
    static let toastExit = Animation.easeOut(duration: 0.18)

    /// Unified card entrance language: nearly flat scale with a lively spring
    /// vertical glide so content settles with weight instead of floating blindly.
    static let cardEntranceScale: CGFloat = 0.988
    static let cardEntranceDuration: Double = 0.56
    static let cardEntranceBounce: Double = 0.28

    static func cardEntrance(
        duration: Double = cardEntranceDuration,
        bounce: Double = cardEntranceBounce
    ) -> Animation {
        .spring(duration: duration, bounce: bounce)
    }
}

// MARK: - Monochrome Editorial Gallery Palette

enum DaySpoolPalette {
    static let warmAmber = Color(red: 0.86, green: 0.54, blue: 0.22)
    static let roseCoral = Color(red: 0.84, green: 0.32, blue: 0.38)
    static let recordingEmerald = Color(red: 0.18, green: 0.66, blue: 0.42)

    /// Matte mist-white window shell & sidebar in Light Mode (#F7F7F8),
    /// deep matte graphite in Dark Mode (#111113).
    static func sidebarBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.067, green: 0.067, blue: 0.075)
            : Color(red: 0.965, green: 0.965, blue: 0.970)
    }

    /// Crisp gallery white canvas in Light Mode (#FFFFFF), elevated studio
    /// charcoal in Dark Mode (#161619) so cards separate cleanly from the shell.
    static func canvasBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.088, green: 0.088, blue: 0.098)
            : Color(red: 0.988, green: 0.988, blue: 0.990)
    }

    /// Clean architectural card surface (#FFFFFF light, #1D1D21 dark).
    static func surfaceBackground(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.116, green: 0.116, blue: 0.130)
            : Color.white
    }

    /// Slightly elevated surface for segmented thumbs & active pills.
    static func elevatedSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.176, green: 0.176, blue: 0.198)
            : Color.white
    }

    /// Subtle neutral tint fill for pills, icon wells, and hover highlights.
    static func subtleSurface(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.06)
            : Color(red: 0.08, green: 0.08, blue: 0.09).opacity(0.045)
    }

    /// Slightly stronger neutral tint for active chips / secondary hover.
    static func subtleSurfaceStrong(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.105)
            : Color(red: 0.08, green: 0.08, blue: 0.09).opacity(0.085)
    }

    /// Hairline border for flat editorial cards, inset frames, and dividers.
    static func hairline(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.09)
            : Color(red: 0.08, green: 0.08, blue: 0.09).opacity(0.08)
    }

    /// Stronger hairline for hover states, focused inputs, and controls.
    static func hairlineStrong(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.17)
            : Color(red: 0.08, green: 0.08, blue: 0.09).opacity(0.15)
    }

    /// High-contrast monochrome ink for primary CTAs and active indicators.
    static func primaryInk(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.953, green: 0.953, blue: 0.961)
            : Color(red: 0.094, green: 0.094, blue: 0.102)
    }

    /// Inverse ink placed on top of a primaryInk pill button.
    static func primaryInkInverse(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.071, green: 0.071, blue: 0.078)
            : Color.white
    }

    /// High-contrast semantic warning ink meeting WCAG AA on light & dark cards.
    static func warningInk(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 1.0, green: 0.702, blue: 0.251)
            : Color(red: 0.62, green: 0.33, blue: 0.02)
    }

    /// Semantic destructive ink for delete actions & error states.
    static func destructiveInk(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.965, green: 0.420, blue: 0.420)
            : Color(red: 0.80, green: 0.16, blue: 0.18)
    }

    /// Soft neutral chart fill for bars at rest.
    static func chartBarRest(for colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color.white.opacity(0.28)
            : Color(red: 0.094, green: 0.094, blue: 0.102).opacity(0.26)
    }

    /// Active monochrome chart bar fill on hover / highlight.
    static func chartBarActive(for colorScheme: ColorScheme) -> Color {
        primaryInk(for: colorScheme)
    }
}

// MARK: - Lifecycle-Safe Animation Activity Gate (Zero Background CPU)

@MainActor
@Observable
final class DaySpoolAppActivityMonitor {
    static let shared = DaySpoolAppActivityMonitor()

    private(set) var isApplicationActive: Bool
    private(set) var isApplicationHidden: Bool
    private(set) var isScreenAsleep = false
    private(set) var isSessionInactive = false

    @ObservationIgnored private var appObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var workspaceObservers: [NSObjectProtocol] = []

    var isActiveAndAwake: Bool {
        isApplicationActive && !isApplicationHidden && !isScreenAsleep && !isSessionInactive
    }

    private init() {
        isApplicationActive = NSApp?.isActive ?? true
        isApplicationHidden = NSApp?.isHidden ?? false

        let center = NotificationCenter.default
        appObservers.append(
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isApplicationActive = true
                    self?.isApplicationHidden = NSApp?.isHidden ?? false
                }
            }
        )
        appObservers.append(
            center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isApplicationActive = false
                }
            }
        )
        appObservers.append(
            center.addObserver(forName: NSApplication.didHideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isApplicationHidden = true
                }
            }
        )
        appObservers.append(
            center.addObserver(forName: NSApplication.didUnhideNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.isApplicationHidden = false
                }
            }
        )

        let workspace = NSWorkspace.shared.notificationCenter
        workspaceObservers.append(
            workspace.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isScreenAsleep = true }
            }
        )
        workspaceObservers.append(
            workspace.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isScreenAsleep = false }
            }
        )
        workspaceObservers.append(
            workspace.addObserver(forName: NSWorkspace.sessionDidResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isSessionInactive = true }
            }
        )
        workspaceObservers.append(
            workspace.addObserver(forName: NSWorkspace.sessionDidBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isSessionInactive = false }
            }
        )
    }

    deinit {
        let center = NotificationCenter.default
        for observer in appObservers { center.removeObserver(observer) }
        let workspace = NSWorkspace.shared.notificationCenter
        for observer in workspaceObservers { workspace.removeObserver(observer) }
    }
}

// MARK: - Staggered Whole-Card Spring Entrance (Vupilo Pattern)

struct DaySpoolStaggeredCardEntranceModifier: ViewModifier {
    let isShowing: Bool
    let index: Int
    let baseOffset: CGFloat
    let offsetIncrement: CGFloat
    let scale: CGFloat
    let duration: Double
    let bounce: Double
    let delayStep: Double

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        isShowing: Bool,
        index: Int,
        baseOffset: CGFloat = 20,
        offsetIncrement: CGFloat = 26,
        scale: CGFloat = DaySpoolMotion.cardEntranceScale,
        duration: Double = DaySpoolMotion.cardEntranceDuration,
        bounce: Double = DaySpoolMotion.cardEntranceBounce,
        delayStep: Double = 0.038
    ) {
        self.isShowing = isShowing
        self.index = index
        self.baseOffset = baseOffset
        self.offsetIncrement = offsetIncrement
        self.scale = scale
        self.duration = duration
        self.bounce = bounce
        self.delayStep = delayStep
    }

    private var yOffset: CGFloat {
        let clamped = min(max(index, 0), 8)
        return baseOffset + CGFloat(clamped) * offsetIncrement
    }

    func body(content: Content) -> some View {
        let shown = reduceMotion || isShowing
        let clamped = min(max(index, 0), 8)

        content
            .scaleEffect(shown ? 1 : scale)
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : yOffset)
            .animation(
                (reduceMotion || !shown)
                    ? nil
                    : DaySpoolMotion.cardEntrance(duration: duration, bounce: bounce)
                        .delay(Double(clamped) * delayStep),
                value: shown
            )
    }
}

extension View {
    func staggeredCardEntrance(
        isShowing: Bool,
        index: Int,
        baseOffset: CGFloat = 20,
        offsetIncrement: CGFloat = 26,
        scale: CGFloat = DaySpoolMotion.cardEntranceScale,
        duration: Double = DaySpoolMotion.cardEntranceDuration,
        bounce: Double = DaySpoolMotion.cardEntranceBounce,
        delayStep: Double = 0.038
    ) -> some View {
        modifier(
            DaySpoolStaggeredCardEntranceModifier(
                isShowing: isShowing,
                index: index,
                baseOffset: baseOffset,
                offsetIncrement: offsetIncrement,
                scale: scale,
                duration: duration,
                bounce: bounce,
                delayStep: delayStep
            )
        )
    }
}

// MARK: - Scroll-Velocity-Aware List Reveal (Vupilo MediaGridRevealEffect Pattern)

struct DaySpoolRevealGeneration: Hashable {
    let screen: AnyHashable
    let visitID: UUID
}

private struct DaySpoolRevealGenerationKey: EnvironmentKey {
    static let defaultValue = DaySpoolRevealGeneration(screen: 0, visitID: UUID())
}

private struct DaySpoolSettledGenerationKey: EnvironmentKey {
    static let defaultValue: DaySpoolRevealGeneration? = nil
}

private struct DaySpoolFlickingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var daySpoolRevealGeneration: DaySpoolRevealGeneration {
        get { self[DaySpoolRevealGenerationKey.self] }
        set { self[DaySpoolRevealGenerationKey.self] = newValue }
    }

    var daySpoolSettledGeneration: DaySpoolRevealGeneration? {
        get { self[DaySpoolSettledGenerationKey.self] }
        set { self[DaySpoolSettledGenerationKey.self] = newValue }
    }

    var isDaySpoolListFlicking: Bool {
        get { self[DaySpoolFlickingKey.self] }
        set { self[DaySpoolFlickingKey.self] = newValue }
    }
}

struct DaySpoolListSettlingModifier: ViewModifier {
    let generation: AnyHashable

    private static let settlingWindow: Duration = .milliseconds(650)
    private static let flickVelocity: Double = 1600

    private final class ScrollVelocityTracker {
        var phase: ScrollPhase = .idle
        var lastScrollTime: CFTimeInterval?
    }

    @State private var settledGeneration: DaySpoolRevealGeneration?
    @State private var isFlicking = false
    @State private var scrollTracker = ScrollVelocityTracker()
    @State private var visitID = UUID()

    func body(content: Content) -> some View {
        let currentGen = DaySpoolRevealGeneration(screen: generation, visitID: visitID)

        content
            .environment(\.daySpoolRevealGeneration, currentGen)
            .environment(\.daySpoolSettledGeneration, settledGeneration)
            .environment(\.isDaySpoolListFlicking, isFlicking)
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y
            } action: { oldOffset, newOffset in
                guard scrollTracker.phase.isScrolling else { return }
                let now = CACurrentMediaTime()
                let previous = scrollTracker.lastScrollTime
                scrollTracker.lastScrollTime = now
                guard let previous, now - previous > 0.001 else { return }
                let velocity = abs(newOffset - oldOffset) / (now - previous)
                let flicking = velocity > Self.flickVelocity
                if flicking != isFlicking {
                    isFlicking = flicking
                }
            }
            .onScrollPhaseChange { _, phase in
                scrollTracker.phase = phase
                if !phase.isScrolling { scrollTracker.lastScrollTime = nil }
                if phase == .idle, isFlicking {
                    isFlicking = false
                }
                if phase != .idle, settledGeneration != currentGen {
                    settledGeneration = currentGen
                }
            }
            .task(id: currentGen) {
                settledGeneration = nil
                isFlicking = false
                scrollTracker.lastScrollTime = nil
                try? await Task.sleep(for: Self.settlingWindow)
                guard !Task.isCancelled else { return }
                settledGeneration = currentGen
            }
    }
}

struct DaySpoolListRevealModifier: ViewModifier {
    let index: Int

    private static let entranceDuration: TimeInterval = 0.44
    private static let entranceBounce: Double = 0.22
    private static let baseOffset: CGFloat = 14
    private static let offsetStep: CGFloat = 4
    private static let maxStaggerOffsetCount: Int = 6
    private static let staggerStep: Double = 0.018
    private static let maxStagger: Double = 0.14

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.daySpoolRevealGeneration) private var revealGeneration
    @Environment(\.daySpoolSettledGeneration) private var settledGeneration
    @Environment(\.isDaySpoolListFlicking) private var isFlicking

    @State private var revealedGeneration: DaySpoolRevealGeneration?
    @State private var isScrollVisible = false
    @State private var appearedWhileFlicking = false

    private var hasSettled: Bool { settledGeneration == revealGeneration }
    private var hasRevealed: Bool { revealedGeneration == revealGeneration }
    private var isEntering: Bool { !hasRevealed && !isFlicking }

    private var delay: Double {
        guard !hasSettled else { return 0 }
        return min(Double(max(index, 0)) * Self.staggerStep, Self.maxStagger)
    }

    func body(content: Content) -> some View {
        let entering = isEntering
        let travels = entering && !reduceMotion
        let openingOffset = Self.baseOffset + CGFloat(min(max(index, 0), Self.maxStaggerOffsetCount)) * Self.offsetStep
        let travelOffset = hasSettled ? Self.baseOffset : openingOffset

        content
            .opacity(entering ? 0 : 1)
            .scaleEffect(travels ? 0.992 : 1)
            .offset(y: travels ? travelOffset : 0)
            .onScrollVisibilityChange(threshold: 0.15) { visible in
                isScrollVisible = visible
                if visible { arrive() }
            }
            .onAppear {
                if isFlicking { appearedWhileFlicking = true }
                if !hasSettled { arrive() }
            }
            .onChange(of: revealGeneration) { _, _ in
                appearedWhileFlicking = false
                if isScrollVisible || !hasSettled { arrive() }
            }
            .onChange(of: isFlicking) { _, flicking in
                if flicking {
                    if isScrollVisible && !hasRevealed { appearedWhileFlicking = true }
                } else if !hasRevealed && (appearedWhileFlicking || isScrollVisible) {
                    appearedWhileFlicking = false
                    revealedGeneration = revealGeneration
                }
            }
    }

    private func arrive() {
        guard !hasRevealed else { return }
        if isFlicking {
            revealedGeneration = revealGeneration
            return
        }
        let anim: Animation = reduceMotion
            ? .easeOut(duration: 0.16)
            : DaySpoolMotion.cardEntrance(duration: Self.entranceDuration, bounce: Self.entranceBounce).delay(delay)
        withAnimation(anim) {
            revealedGeneration = revealGeneration
        }
    }
}

extension View {
    func daySpoolListSettling(generation: AnyHashable) -> some View {
        modifier(DaySpoolListSettlingModifier(generation: generation))
    }

    func daySpoolListReveal(index: Int) -> some View {
        modifier(DaySpoolListRevealModifier(index: index))
    }
}

// MARK: - Hover Lift, Card Rim & Shimmer Sweep

struct DaySpoolHoverLiftModifier: ViewModifier {
    let isHovered: Bool
    var scale: CGFloat = 1.012
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(isHovered && !reduceMotion ? scale : 1)
            .animation(reduceMotion ? nil : DaySpoolMotion.hover, value: isHovered)
    }
}

struct DaySpoolCardRimModifier: ViewModifier {
    let isSelected: Bool
    let isHovered: Bool
    var cornerRadius: CGFloat = DaySpoolRadius.card

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .clipShape(shape)
            .background {
                shape
                    .fill(DaySpoolPalette.surfaceBackground(for: colorScheme))
                    .shadow(
                        color: .black.opacity(shadowOpacity),
                        radius: isSelected || isHovered ? 11 : 4,
                        y: isSelected || isHovered ? 4 : 1.5
                    )
                    .animation(DaySpoolMotion.hover, value: isHovered)
            }
            .overlay {
                shape
                    .strokeBorder(
                        isSelected
                            ? DaySpoolPalette.primaryInk(for: colorScheme).opacity(colorScheme == .dark ? 0.65 : 0.72)
                            : (isHovered
                                ? DaySpoolPalette.hairlineStrong(for: colorScheme)
                                : DaySpoolPalette.hairline(for: colorScheme)),
                        lineWidth: isSelected ? 1.5 : DaySpoolRadius.hairline
                    )
                    .allowsHitTesting(false)
                    .animation(DaySpoolMotion.hover, value: isHovered)
            }
    }

    private var shadowOpacity: Double {
        if colorScheme == .dark {
            if isSelected { return 0.36 }
            return isHovered ? 0.30 : 0.18
        } else {
            if isSelected { return 0.10 }
            return isHovered ? 0.075 : 0.035
        }
    }
}

extension View {
    func daySpoolHoverLift(isHovered: Bool, scale: CGFloat = 1.012) -> some View {
        modifier(DaySpoolHoverLiftModifier(isHovered: isHovered, scale: scale))
    }

    func daySpoolCardRim(
        isSelected: Bool,
        isHovered: Bool,
        cornerRadius: CGFloat = DaySpoolRadius.card
    ) -> some View {
        modifier(DaySpoolCardRimModifier(isSelected: isSelected, isHovered: isHovered, cornerRadius: cornerRadius))
    }
}

struct DaySpoolShimmerSweep: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isVisible = false
    @State private var phase: CGFloat = -1.15
    private let activity = DaySpoolAppActivityMonitor.shared

    private static let sheenStops: [Gradient.Stop] = [
        .init(color: .clear, location: 0.00),
        .init(color: .white.opacity(0.012), location: 0.22),
        .init(color: .white.opacity(0.04), location: 0.40),
        .init(color: .white.opacity(0.07), location: 0.50),
        .init(color: .white.opacity(0.04), location: 0.60),
        .init(color: .white.opacity(0.012), location: 0.78),
        .init(color: .clear, location: 1.00)
    ]

    var body: some View {
        if !reduceMotion && activity.isActiveAndAwake {
            Group {
                if isVisible {
                    LinearGradient(stops: Self.sheenStops, startPoint: .leading, endPoint: .trailing)
                        .scaleEffect(x: 1.25, y: 2.2)
                        .rotationEffect(.degrees(12))
                        .modifier(DaySpoolSheenDriftModifier(phase: phase))
                        .transition(.opacity)
                        .onAppear {
                            phase = -1.15
                            withAnimation(.easeInOut(duration: 2.8).repeatForever(autoreverses: false)) {
                                phase = 2.25
                            }
                        }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .allowsHitTesting(false)
            .task {
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.35)) { isVisible = true }
            }
        }
    }
}

private struct DaySpoolSheenDriftModifier: ViewModifier, Animatable {
    var phase: CGFloat
    var animatableData: CGFloat {
        get { phase }
        set { phase = newValue }
    }

    func body(content: Content) -> some View {
        content.visualEffect { effect, proxy in
            effect.offset(x: phase * proxy.size.width * 1.15)
        }
    }
}

// MARK: - App & File Icon Cache + Accent Palette

@MainActor
final class AppVisualCache {
    static let shared = AppVisualCache()

    private var appIcons: [String: NSImage] = [:]
    private var missingBundles: Set<String> = []
    private var fileTypeIcons: [String: NSImage] = [:]

    /// Restrained desaturated studio accents used sparingly for fallback initials.
    private static let palette: [Color] = [
        Color(red: 0.30, green: 0.44, blue: 0.68),
        Color(red: 0.42, green: 0.38, blue: 0.66),
        Color(red: 0.24, green: 0.54, blue: 0.52),
        Color(red: 0.68, green: 0.46, blue: 0.28),
        Color(red: 0.64, green: 0.34, blue: 0.44),
        Color(red: 0.28, green: 0.54, blue: 0.40),
        Color(red: 0.32, green: 0.48, blue: 0.60),
        Color(red: 0.50, green: 0.38, blue: 0.62)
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

// MARK: - Semantic Styling Extensions (Restrained Monochrome-First)

extension EventKind {
    var tint: Color {
        switch self {
        case .activity: Color(red: 0.34, green: 0.48, blue: 0.72)
        case .edit: Color(red: 0.26, green: 0.56, blue: 0.44)
        case .ocr: DaySpoolPalette.warmAmber
        case .file: Color(red: 0.48, green: 0.42, blue: 0.68)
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
        case .appeared: "plus.circle"
        case .modified: "pencil.circle"
        case .removed: "minus.circle"
        case .renamedOrMoved: "arrow.right.circle"
        case .changed: "circle.lefthalf.filled"
        case .batch: "square.stack.3d.up"
        case .incomplete: "exclamationmark.triangle"
        }
    }

    var tint: Color {
        switch self {
        case .removed: DaySpoolPalette.roseCoral
        case .incomplete: DaySpoolPalette.warmAmber
        default: .secondary
        }
    }
}

extension ReportContent.Status {
    var tint: Color {
        switch self {
        case .completed: .primary
        case .inProgress: .secondary
        case .observed: .secondary
        case .blocked: DaySpoolPalette.warmAmber
        case .next: .secondary
        }
    }

    var icon: String {
        switch self {
        case .completed: "checkmark.circle.fill"
        case .inProgress: "arrow.trianglehead.2.clockwise.rotate.90"
        case .observed: "eye"
        case .blocked: "exclamationmark.triangle.fill"
        case .next: "arrow.forward.circle"
        }
    }
}

extension ReportContent.Responsibility {
    var tint: Color { .secondary }

    var icon: String {
        switch self {
        case .personalDirect: "person"
        case .personalDelegated: "sparkles"
        case .personalDecision: "checkmark.seal"
        case .teamWork: "person.2"
        case .observed: "eye"
        case .background: "circle.dotted"
        case .unknown: "questionmark.circle"
        }
    }
}

extension ReportContent.Category {
    var tint: Color { .secondary }

    var icon: String {
        switch self {
        case .work: "briefcase"
        case .personal: "house"
        case .other: "tag"
        }
    }
}

enum TagPalette {
    /// Muted editorial pigment dots so user tags remain scannable without neon glare.
    static func color(for name: String) -> Color {
        switch name.lowercased() {
        case "blue": Color(red: 0.32, green: 0.52, blue: 0.82)
        case "indigo": Color(red: 0.46, green: 0.44, blue: 0.78)
        case "teal": Color(red: 0.24, green: 0.60, blue: 0.56)
        case "orange": Color(red: 0.82, green: 0.54, blue: 0.26)
        case "green": Color(red: 0.30, green: 0.62, blue: 0.44)
        case "rose": Color(red: 0.76, green: 0.38, blue: 0.48)
        case "purple": Color(red: 0.58, green: 0.44, blue: 0.76)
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

// MARK: - Editorial Gallery Primitives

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
                    .fill(accent.opacity(0.85))
                Text(initial.isEmpty ? "?" : initial)
                    .font(.dayspool(size: size * 0.44, weight: .semibold))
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

/// Flat architectural gallery card with continuous corners, 0.75pt hairline stroke,
/// and subtle analytical drop shadow.
struct SurfaceCard<Content: View>: View {
    var padding: CGFloat = 18
    var cornerRadius: CGFloat = DaySpoolRadius.card
    var elevated: Bool = false
    @ViewBuilder let content: Content

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .padding(padding)
            .background {
                shape
                    .fill(DaySpoolPalette.surfaceBackground(for: colorScheme))
                    .shadow(
                        color: .black.opacity(colorScheme == .dark ? (elevated ? 0.30 : 0.18) : (elevated ? 0.065 : 0.032)),
                        radius: elevated ? 10 : 4,
                        y: elevated ? 3 : 1.5
                    )
            }
            .overlay {
                shape
                    .strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                    .allowsHitTesting(false)
            }
    }
}

/// Quiet monochrome architectural icon tile (VupiloIconTile pattern).
struct DaySpoolIconTile: View {
    enum Size {
        case regular
        case compact
        case large

        var dimension: CGFloat {
            switch self {
            case .compact: 22
            case .regular: 30
            case .large: 36
            }
        }

        var cornerRadius: CGFloat {
            switch self {
            case .compact: DaySpoolRadius.compactIconTile
            case .regular: DaySpoolRadius.iconTile
            case .large: 10
            }
        }

        var fontSize: CGFloat {
            switch self {
            case .compact: 11
            case .regular: 13.5
            case .large: 16
            }
        }
    }

    let systemImage: String
    var tint: Color? = nil
    var size: Size = .regular
    var usesSemanticTint: Bool = false

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size.cornerRadius, style: .continuous)
        let isDark = colorScheme == .dark
        let resolvedTint = tint ?? DaySpoolPalette.primaryInk(for: colorScheme)
        let foreground = usesSemanticTint ? resolvedTint : Color.primary.opacity(isDark ? 0.86 : 0.78)
        let background = usesSemanticTint ? resolvedTint.opacity(isDark ? 0.16 : 0.10) : DaySpoolPalette.subtleSurface(for: colorScheme)
        let border = usesSemanticTint ? resolvedTint.opacity(isDark ? 0.32 : 0.24) : DaySpoolPalette.hairline(for: colorScheme)

        Image(systemName: systemImage)
            .font(.dayspool(size: size.fontSize, weight: .medium))
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(foreground)
            .frame(width: size.dimension, height: size.dimension)
            .background(background, in: shape)
            .overlay {
                shape.strokeBorder(border, lineWidth: DaySpoolRadius.hairline)
            }
            .accessibilityHidden(true)
    }
}

/// Editorial section header with monospaced numeric count transition.
struct DaySpoolSectionHeader<Trailing: View>: View {
    let title: String
    var subtitle: String? = nil
    var count: Int? = nil
    @ViewBuilder var trailing: () -> Trailing

    init(
        _ title: String,
        subtitle: String? = nil,
        count: Int? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.count = count
        self.trailing = trailing
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Text(title)
                        .font(.dayspool(size: 15, weight: .semibold))
                        .tracking(-0.2)
                        .foregroundStyle(.primary)

                    if let count {
                        Text("\(count)")
                            .font(.dayspool(size: 13, weight: .medium))
                            .monospacedDigit()
                            .contentTransition(.numericText())
                            .foregroundStyle(.secondary)
                    }
                }
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer(minLength: 8)

            trailing()
        }
    }
}

/// Quiet monochrome status pill; only semantic warning/error tones introduce color.
struct StatusPill: View {
    enum Tone {
        case neutral
        case ink
        case active
        case warning
        case error
        case dot(Color)
    }

    let text: String
    var icon: String? = nil
    var tone: Tone = .neutral

    @Environment(\.colorScheme) private var colorScheme

    init(text: String, icon: String? = nil, tone: Tone = .neutral) {
        self.text = text
        self.icon = icon
        self.tone = tone
    }

    /// Backwards-compatible initializer mapping legacy colors to restrained editorial tones.
    init(text: String, icon: String? = nil, tint: Color) {
        self.text = text
        self.icon = icon
        if tint == .orange || tint == DaySpoolPalette.warmAmber {
            self.tone = .warning
        } else if tint == .red || tint == DaySpoolPalette.roseCoral {
            self.tone = .error
        } else if tint == .green {
            self.tone = .active
        } else if tint == .secondary || tint == .primary {
            self.tone = .neutral
        } else {
            self.tone = .dot(tint)
        }
    }

    var body: some View {
        HStack(spacing: 5) {
            switch tone {
            case .dot(let color):
                Circle()
                    .fill(color.opacity(0.9))
                    .frame(width: 6, height: 6)
            case .active:
                Circle()
                    .fill(DaySpoolPalette.recordingEmerald)
                    .frame(width: 6, height: 6)
            default:
                if let icon {
                    Image(systemName: icon)
                        .font(.dayspool(size: 10, weight: .semibold))
                }
            }
            Text(text)
                .font(.dayspool(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(foregroundColor)
        .padding(.horizontal, 8.5)
        .padding(.vertical, 3.5)
        .background(backgroundFill, in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(borderColor, lineWidth: DaySpoolRadius.hairline)
        }
    }

    private var foregroundColor: Color {
        switch tone {
        case .neutral, .dot, .active:
            Color.primary.opacity(colorScheme == .dark ? 0.86 : 0.80)
        case .ink:
            DaySpoolPalette.primaryInkInverse(for: colorScheme)
        case .warning:
            DaySpoolPalette.warningInk(for: colorScheme)
        case .error:
            DaySpoolPalette.destructiveInk(for: colorScheme)
        }
    }

    private var backgroundFill: Color {
        switch tone {
        case .neutral, .dot, .active:
            DaySpoolPalette.subtleSurface(for: colorScheme)
        case .ink:
            DaySpoolPalette.primaryInk(for: colorScheme)
        case .warning:
            DaySpoolPalette.warmAmber.opacity(colorScheme == .dark ? 0.16 : 0.11)
        case .error:
            DaySpoolPalette.roseCoral.opacity(colorScheme == .dark ? 0.16 : 0.10)
        }
    }

    private var borderColor: Color {
        switch tone {
        case .neutral, .dot, .active:
            DaySpoolPalette.hairline(for: colorScheme)
        case .ink:
            .clear
        case .warning:
            DaySpoolPalette.warmAmber.opacity(colorScheme == .dark ? 0.32 : 0.25)
        case .error:
            DaySpoolPalette.roseCoral.opacity(colorScheme == .dark ? 0.34 : 0.25)
        }
    }
}

// MARK: - Tactile Monochrome Pill Button Styles (Vupilo Pattern)

enum DaySpoolPillMetrics {
    static func minHeight(for controlSize: ControlSize) -> CGFloat {
        switch controlSize {
        case .mini: 24
        case .small: 28
        case .regular: 32
        case .large, .extraLarge: 38
        @unknown default: 32
        }
    }

    static func horizontalPadding(for controlSize: ControlSize) -> CGFloat {
        switch controlSize {
        case .mini: 10
        case .small: 12
        case .regular: 15
        case .large, .extraLarge: 18
        @unknown default: 15
        }
    }

    static func font(for controlSize: ControlSize, prominent: Bool) -> Font {
        let weight: Font.Weight = prominent ? .semibold : .medium
        switch controlSize {
        case .mini: return .dayspool(size: 11, weight: weight)
        case .small: return .dayspool(size: 12, weight: weight)
        case .regular: return .dayspool(size: 13, weight: weight)
        case .large, .extraLarge: return .dayspool(size: 14, weight: weight)
        @unknown default: return .dayspool(size: 13, weight: weight)
        }
    }
}

struct DaySpoolPrimaryPillButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(DaySpoolPillMetrics.font(for: controlSize, prominent: true))
            .foregroundStyle(DaySpoolPalette.primaryInkInverse(for: colorScheme))
            .padding(.horizontal, DaySpoolPillMetrics.horizontalPadding(for: controlSize))
            .frame(minHeight: DaySpoolPillMetrics.minHeight(for: controlSize))
            .background(DaySpoolPalette.primaryInk(for: colorScheme), in: Capsule())
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.26 : 0.14),
                radius: configuration.isPressed ? 2 : 7,
                y: configuration.isPressed ? 1 : 2.5
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(isEnabled ? (configuration.isPressed ? 0.90 : 1.0) : 0.42)
            .animation(reduceMotion ? nil : DaySpoolMotion.press, value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

struct DaySpoolSecondaryPillButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let fill: Color = {
            if colorScheme == .dark {
                if configuration.isPressed { return Color.white.opacity(0.13) }
                return isHovered ? Color.white.opacity(0.10) : Color.white.opacity(0.06)
            } else {
                if configuration.isPressed { return Color(red: 0.08, green: 0.08, blue: 0.09).opacity(0.08) }
                return isHovered ? Color.white : Color.white.opacity(0.92)
            }
        }()

        return configuration.label
            .font(DaySpoolPillMetrics.font(for: controlSize, prominent: false))
            .foregroundStyle(DaySpoolPalette.primaryInk(for: colorScheme).opacity(0.90))
            .padding(.horizontal, DaySpoolPillMetrics.horizontalPadding(for: controlSize))
            .frame(minHeight: DaySpoolPillMetrics.minHeight(for: controlSize))
            .background(fill, in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(
                        isHovered
                            ? DaySpoolPalette.hairlineStrong(for: colorScheme)
                            : DaySpoolPalette.hairline(for: colorScheme),
                        lineWidth: 0.85
                    )
            }
            .shadow(
                color: .black.opacity(colorScheme == .dark ? 0.16 : 0.045),
                radius: configuration.isPressed ? 1 : 3.5,
                y: configuration.isPressed ? 0.5 : 1.2
            )
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.42)
            .animation(reduceMotion ? nil : DaySpoolMotion.press, value: configuration.isPressed)
            .animation(reduceMotion ? nil : DaySpoolMotion.hover, value: isHovered)
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
    }
}

struct DaySpoolDestructivePillButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlSize) private var controlSize
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let ink = DaySpoolPalette.destructiveInk(for: colorScheme)
        return configuration.label
            .font(DaySpoolPillMetrics.font(for: controlSize, prominent: false))
            .foregroundStyle(ink)
            .padding(.horizontal, DaySpoolPillMetrics.horizontalPadding(for: controlSize))
            .frame(minHeight: DaySpoolPillMetrics.minHeight(for: controlSize))
            .background(
                ink.opacity(configuration.isPressed ? 0.18 : (isHovered ? 0.13 : 0.08)),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(ink.opacity(isHovered ? 0.38 : 0.24), lineWidth: 0.85)
            }
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1.0)
            .opacity(isEnabled ? 1.0 : 0.42)
            .animation(reduceMotion ? nil : DaySpoolMotion.press, value: configuration.isPressed)
            .animation(reduceMotion ? nil : DaySpoolMotion.hover, value: isHovered)
            .contentShape(Capsule())
            .onHover { isHovered = $0 }
    }
}

// MARK: - MatchedGeometry Segmented Control (Vupilo Pattern)

struct DaySpoolSegmentedControl<Option: Hashable & Identifiable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var thumbNamespace

    var body: some View {
        let trackShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let thumbShape = RoundedRectangle(cornerRadius: 7, style: .continuous)

        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option == selection
                Button {
                    if reduceMotion {
                        selection = option
                    } else {
                        withAnimation(DaySpoolMotion.segmented) {
                            selection = option
                        }
                    }
                } label: {
                    Text(title(option))
                        .font(.dayspool(size: 12, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 11)
                        .frame(minHeight: 26)
                        .frame(maxWidth: .infinity)
                        .background {
                            if isSelected {
                                thumbShape
                                    .fill(DaySpoolPalette.elevatedSurface(for: colorScheme))
                                    .overlay {
                                        thumbShape.strokeBorder(
                                            DaySpoolPalette.hairline(for: colorScheme),
                                            lineWidth: DaySpoolRadius.hairline
                                        )
                                    }
                                    .shadow(
                                        color: .black.opacity(colorScheme == .dark ? 0.24 : 0.06),
                                        radius: 2.5,
                                        y: 1
                                    )
                                    .matchedGeometryEffect(id: "thumb", in: thumbNamespace)
                            }
                        }
                        .contentShape(thumbShape)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: trackShape)
        .overlay {
            trackShape
                .strokeBorder(DaySpoolPalette.hairline(for: colorScheme), lineWidth: DaySpoolRadius.hairline)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - Search Field Well

struct DaySpoolSearchField: View {
    let placeholder: String
    @Binding var text: String
    var isLoading: Bool = false

    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isFocused: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: DaySpoolRadius.control, style: .continuous)
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass")
                .font(.dayspool(size: 12.5, weight: .medium))
                .foregroundStyle(.secondary)

            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .font(.dayspool(size: 13))
                .focused($isFocused)

            if isLoading {
                ProgressView().controlSize(.mini)
            } else if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.dayspool(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: shape)
        .overlay {
            shape.strokeBorder(
                isFocused
                    ? DaySpoolPalette.primaryInk(for: colorScheme).opacity(0.40)
                    : DaySpoolPalette.hairline(for: colorScheme),
                lineWidth: isFocused ? 1.0 : DaySpoolRadius.hairline
            )
            .allowsHitTesting(false)
        }
        .animation(DaySpoolMotion.hover, value: isFocused)
        .animation(DaySpoolMotion.hover, value: text.isEmpty)
    }
}

// MARK: - Sidebar Bottom Fade Mask (Vupilo Pattern)

struct DaySpoolSidebarBottomFadeMask: View {
    let clearBottomHeight: CGFloat
    var transitionHeight: CGFloat = 28

    private static let maskStops: [Gradient.Stop] = [
        .init(color: .black, location: 0),
        .init(color: .black.opacity(0.90), location: 0.18),
        .init(color: .black.opacity(0.52), location: 0.46),
        .init(color: .black.opacity(0.16), location: 0.74),
        .init(color: .clear, location: 1)
    ]

    var body: some View {
        VStack(spacing: 0) {
            Color.black
            LinearGradient(stops: Self.maskStops, startPoint: .top, endPoint: .bottom)
                .frame(height: transitionHeight)
            if clearBottomHeight > 0 {
                Color.clear.frame(height: clearBottomHeight)
            }
        }
        .ignoresSafeArea(.container, edges: .bottom)
    }
}

// MARK: - Lifecycle-Safe Pulsing Dot & Tactile Copy Button

struct PulsingDot: View {
    let color: Color
    var active: Bool = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let appActivity = DaySpoolAppActivityMonitor.shared
    @State private var pulsing = false

    private var shouldPulse: Bool {
        active && !reduceMotion && appActivity.isActiveAndAwake
    }

    var body: some View {
        ZStack {
            if shouldPulse {
                Circle()
                    .fill(color.opacity(0.32))
                    .frame(width: 12, height: 12)
                    .scaleEffect(pulsing ? 1.4 : 0.72)
                    .opacity(pulsing ? 0.0 : 0.85)
                    .animation(.easeOut(duration: 1.7).repeatForever(autoreverses: false), value: pulsing)
                    .onAppear { pulsing = true }
                    .onDisappear { pulsing = false }
            }
            Circle()
                .fill(color)
                .frame(width: 6.5, height: 6.5)
        }
        .frame(width: 13, height: 13)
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
            withAnimation(DaySpoolMotion.stateChange) { copied = true }
            Task {
                try? await Task.sleep(for: .seconds(1.6))
                withAnimation(DaySpoolMotion.stateChange) { copied = false }
            }
        } label: {
            Label(copied ? "Copied" : label, systemImage: copied ? "checkmark" : "doc.on.doc")
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
        .controlSize(.small)
    }
}
