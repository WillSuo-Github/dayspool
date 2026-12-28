import AppKit
import SwiftUI

struct WelcomeView: View {
    let model: DaySpoolModel
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var colorScheme
    @State private var showEntrance = false

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                // Editorial Hero
                VStack(spacing: 12) {
                    if let appIcon = NSApp.applicationIconImage {
                        Image(nsImage: appIcon)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 84, height: 84)
                            .shadow(color: .black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 14, y: 6)
                    } else {
                        DaySpoolIconTile(systemImage: "clock.arrow.trianglehead.counterclockwise.rotate.90", size: .large)
                    }

                    Text("PRIVATE MAC JOURNAL")
                        .font(.dayspool(size: 10.5, weight: .semibold))
                        .tracking(1.4)
                        .foregroundStyle(.secondary)

                    Text("Welcome to DaySpool")
                        .font(.dayspool(size: 32, weight: .bold))
                        .tracking(-0.7)

                    Text("Your Mac’s day, organized locally and ready to revisit.")
                        .font(.dayspool(size: 16, weight: .regular))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 16)
                .staggeredCardEntrance(isShowing: showEntrance, index: 0)

                // Feature Grid
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    featureCard(
                        icon: "chart.bar.xaxis",
                        title: "Daily Overview & Rhythm",
                        description: "See where your time goes across apps, hourly rhythm charts, and searchable sessions."
                    )
                    .staggeredCardEntrance(isShowing: showEntrance, index: 1)

                    featureCard(
                        icon: "character.cursor.ibeam",
                        title: "Context-Aware Text Edits",
                        description: "Optionally capture text changes in supported apps. Password fields are always skipped."
                    )
                    .staggeredCardEntrance(isShowing: showEntrance, index: 2)

                    featureCard(
                        icon: "text.viewfinder",
                        title: "Optional OCR & File Monitor",
                        description: "Opt into in-memory window OCR or disk file activity whenever you want deeper recall."
                    )
                    .staggeredCardEntrance(isShowing: showEntrance, index: 3)

                    featureCard(
                        icon: "sparkles",
                        title: "Traceable AI Reports",
                        description: "Connect your local CLI or model provider to turn days and weeks into cited summaries."
                    )
                    .staggeredCardEntrance(isShowing: showEntrance, index: 4)
                }

                // Live Permission Strip
                SurfaceCard(padding: 16, cornerRadius: DaySpoolRadius.card) {
                    HStack(spacing: 14) {
                        DaySpoolIconTile(
                            systemImage: model.accessibilityGranted ? "checkmark.shield" : "hand.raised",
                            tint: model.accessibilityGranted ? DaySpoolPalette.recordingEmerald : DaySpoolPalette.warmAmber,
                            size: .regular,
                            usesSemanticTint: !model.accessibilityGranted
                        )
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AccessibilityReader.permissionName)
                                .font(.dayspool(size: 13.5, weight: .semibold))
                            Text(model.accessibilityGranted
                                 ? "Granted — DaySpool can record window titles and text edits."
                                 : "Recommended for window titles and text edits. App tracking works even without it.")
                                .font(.dayspool(size: 12))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !model.accessibilityGranted {
                            Button("Grant Access") { model.requestAccessibility() }
                                .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                                .controlSize(.small)
                        } else {
                            StatusPill(text: "Granted", tone: .active)
                        }
                    }
                }
                .staggeredCardEntrance(isShowing: showEntrance, index: 5)

                if let error = model.captureError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(DaySpoolPalette.destructiveInk(for: colorScheme))
                }

                // CTA Row
                VStack(spacing: 12) {
                    HStack(spacing: 12) {
                        Button {
                            model.acceptCapture()
                        } label: {
                            Label("Start Recording", systemImage: "record.circle")
                        }
                        .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)

                        Button("Customize Settings") {
                            openSettings()
                        }
                        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                        .controlSize(.large)
                    }

                    Label("100% local SQLite storage · Pause or exclude any app anytime from the menu bar", systemImage: "lock.shield")
                        .font(.dayspool(size: 11.5))
                        .foregroundStyle(.secondary)
                }
                .staggeredCardEntrance(isShowing: showEntrance, index: 6)
            }
            .padding(36)
            .frame(maxWidth: 700)
            .frame(maxWidth: .infinity)
        }
        .background(DaySpoolPalette.canvasBackground(for: colorScheme).ignoresSafeArea())
        .onAppear(perform: model.refreshPermissions)
        .task {
            try? await Task.sleep(for: .milliseconds(50))
            guard !Task.isCancelled else { return }
            showEntrance = true
        }
    }

    private func featureCard(icon: String, title: String, description: String) -> some View {
        SurfaceCard(padding: 18, cornerRadius: DaySpoolRadius.card) {
            VStack(alignment: .leading, spacing: 10) {
                DaySpoolIconTile(systemImage: icon, size: .regular)
                Text(title)
                    .font(.dayspool(size: 14, weight: .semibold))
                    .tracking(-0.15)
                Text(description)
                    .font(.dayspool(size: 12))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
