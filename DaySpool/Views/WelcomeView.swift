import AppKit
import SwiftUI

struct WelcomeView: View {
    let model: DaySpoolModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        ScrollView {
            VStack(spacing: 26) {
                // Hero
                VStack(spacing: 12) {
                    if let appIcon = NSApp.applicationIconImage {
                        Image(nsImage: appIcon)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 88, height: 88)
                    } else {
                        ZStack {
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color(red: 0.24, green: 0.48, blue: 0.96), Color(red: 0.45, green: 0.34, blue: 0.92)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                )
                                .frame(width: 72, height: 72)
                                .shadow(color: Color.accentColor.opacity(0.28), radius: 14, y: 6)

                            Image(systemName: "clock.arrow.trianglehead.counterclockwise.rotate.90")
                                .font(.system(size: 32, weight: .semibold))
                                .foregroundStyle(.white)
                        }
                    }

                    Text("Welcome to DaySpool")
                        .font(.largeTitle.weight(.bold))

                    Text("Your Mac's day, organized locally and ready to revisit.")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .padding(.top, 12)

                // Feature Grid
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    featureCard(
                        icon: "chart.bar.xaxis",
                        tint: EventKind.activity.tint,
                        title: "Daily Overview & Rhythm",
                        description: "See where your time goes across apps, hourly activity charts, and searchable sessions."
                    )
                    featureCard(
                        icon: "character.cursor.ibeam",
                        tint: EventKind.edit.tint,
                        title: "Context-Aware Text Edits",
                        description: "Optionally capture observed text changes in supported apps. Password fields are always skipped."
                    )
                    featureCard(
                        icon: "text.viewfinder",
                        tint: EventKind.ocr.tint,
                        title: "Optional OCR & File Monitor",
                        description: "Opt into on-device window OCR or disk file activity whenever you want deeper recall."
                    )
                    featureCard(
                        icon: "sparkles",
                        tint: EventKind.file.tint,
                        title: "Traceable AI Reports",
                        description: "Connect Codex CLI to turn hours, days, and weeks into clean summaries linked to real sources."
                    )
                }

                // Live Permission Strip
                SurfaceCard(padding: 14) {
                    HStack(spacing: 12) {
                        Image(systemName: model.accessibilityGranted ? "checkmark.shield.fill" : "hand.raised.circle.fill")
                            .font(.title2)
                            .foregroundStyle(model.accessibilityGranted ? .green : .orange)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(AccessibilityReader.permissionName)
                                .font(.subheadline.weight(.semibold))
                            Text(model.accessibilityGranted
                                 ? "Granted — DaySpool can record window titles and text edits."
                                 : "Recommended for window titles and text edits. App tracking works even without it.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !model.accessibilityGranted {
                            Button("Grant Access") { model.requestAccessibility() }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        } else {
                            StatusPill(text: "Granted", icon: "checkmark", tint: .green)
                        }
                    }
                }

                if let error = model.captureError {
                    Text(error)
                        .font(.callout)
                        .foregroundStyle(.red)
                }

                // CTA Row
                VStack(spacing: 10) {
                    HStack(spacing: 12) {
                        Button {
                            model.acceptCapture()
                        } label: {
                            Label("Start Recording", systemImage: "record.circle")
                                .font(.headline)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.large)
                        .keyboardShortcut(.defaultAction)

                        Button("Customize Settings") {
                            openSettings()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                    }

                    Label("100% local SQLite storage · Pause or exclude any app anytime from the menu bar", systemImage: "lock.shield")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(36)
            .frame(maxWidth: 680)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear(perform: model.refreshPermissions)
    }

    private func featureCard(icon: String, tint: Color, title: String, description: String) -> some View {
        SurfaceCard(padding: 16, cornerRadius: 12) {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.title2)
                    .foregroundStyle(tint)
                Text(title)
                    .font(.headline)
                Text(description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
