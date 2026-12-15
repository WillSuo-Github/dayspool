import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PreferencesView: View {
    @Bindable var model: DaySpoolModel
    @State private var confirmingClear = false

    var body: some View {
        TabView {
            capture.tabItem { Label("Capture", systemImage: "record.circle") }
            reports.tabItem { Label("AI Reports", systemImage: "sparkles") }
            data.tabItem { Label("Privacy & Data", systemImage: "externaldrive") }
        }
        .padding(14)
        .frame(width: 650, height: 550)
    }

    // MARK: - Capture Tab

    private var capture: some View {
        Form {
            Section("Permissions") {
                LabeledContent(AccessibilityReader.permissionName) {
                    HStack(spacing: 8) {
                        StatusPill(
                            text: model.accessibilityGranted ? "Granted" : "Not Granted",
                            icon: model.accessibilityGranted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
                            tint: model.accessibilityGranted ? .green : .orange
                        )
                        if !model.accessibilityGranted {
                            Button("Grant…", action: model.requestAccessibility)
                                .controlSize(.small)
                            Button("System Settings", action: model.openAccessibilitySettings)
                                .controlSize(.small)
                        }
                    }
                }

                LabeledContent("Screen Recording") {
                    HStack(spacing: 8) {
                        StatusPill(
                            text: model.screenGranted ? "Granted" : (model.ocrEnabled ? "Required for OCR" : "Optional"),
                            icon: model.screenGranted ? "checkmark.circle.fill" : "camera.viewfinder",
                            tint: model.screenGranted ? .green : (model.ocrEnabled ? .orange : .secondary)
                        )
                        if !model.screenGranted {
                            Button("Grant…", action: model.requestScreenRecording)
                                .controlSize(.small)
                        }
                    }
                }
            }

            Section("Capture Channels") {
                Toggle("Record text edits in supported apps", isOn: $model.textEnabled)
                Toggle("Read text from focused window screenshots (OCR)", isOn: $model.ocrEnabled)
                Toggle("Record and summarize file changes", isOn: Binding(
                    get: { model.filesEnabled }, set: model.setFileActivityEnabled
                ))
                Text("Screenshots used for OCR are processed strictly in memory and never saved to disk. File Activity ignores build caches and hidden dev directories, and never reads file contents.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Excluded Apps") {
                if model.excludedApps.isEmpty {
                    Text("No custom excluded apps. Password managers and secure fields are excluded automatically.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    appRows(model.excludedApps) { model.excludedApps.remove($0) }
                }
                HStack {
                    Button {
                        excludeApp()
                    } label: {
                        Label("Add Excluded App…", systemImage: "plus")
                    }
                    Spacer()
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.textEnabled) { model.applyCaptureSettings() }
        .onChange(of: model.ocrEnabled) { model.applyCaptureSettings() }
        .onChange(of: model.excludedApps) { model.applyCaptureSettings() }
        .onAppear(perform: model.refreshPermissions)
    }

    // MARK: - Reports Tab

    private var reports: some View {
        Form {
            Section("Codex CLI") {
                LabeledContent("Status") {
                    if let executable = model.codexExecutable {
                        StatusPill(text: "Found", icon: "checkmark.circle.fill", tint: .green)
                            .help(executable.path)
                    } else {
                        StatusPill(text: "Not Found", icon: "xmark.circle.fill", tint: .red)
                    }
                }

                LabeledContent("Executable") {
                    Text(model.codexExecutable?.path ?? "Not detected")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                HStack(spacing: 8) {
                    Button("Choose Executable…", action: chooseCodex)
                    if !model.codexPath.isEmpty {
                        Button("Use Auto-Detected") { model.selectCodex(at: "") }
                    }
                }

                Toggle("Generate reports with Codex", isOn: Binding(
                    get: { model.codexEnabled }, set: model.setCodexEnabled
                ))
                .disabled(model.codexExecutable == nil && !model.codexEnabled)

                Text("Uses your existing Codex CLI login (`codex login`) in read-only ephemeral mode with tools and web search disabled. Screenshots and the database stay on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let message = model.statusMessage {
                    HStack {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(message)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Dismiss") { model.dismissStatusMessage() }
                            .controlSize(.mini)
                    }
                }
            }

            Section("Generation") {
                Picker("Report Language", selection: $model.reportLanguage) {
                    ForEach(["Auto", "English", "Simplified Chinese", "Traditional Chinese"], id: \.self) {
                        Text($0).tag($0)
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        model.generateLastHour()
                    } label: {
                        Label("Generate Last Hour", systemImage: "sparkles")
                    }
                    .disabled(!model.codexEnabled || model.generating)

                    Button {
                        model.generateManualDayReport()
                    } label: {
                        Label("Summarize Selected Day", systemImage: "sun.max")
                    }
                    .disabled(!model.codexEnabled || model.generating)

                    Button("Retry Pending", action: model.retryReports)
                        .disabled(!model.codexEnabled || model.generating)
                }
            }
        }
        .formStyle(.grouped)
        .onChange(of: model.reportLanguage) { model.saveReportSettings() }
    }

    // MARK: - Data Tab

    private var data: some View {
        let stats = model.databaseStats
        return Form {
            Section("Local Journal Storage") {
                LabeledContent("Database Size") {
                    Text(DurationFormatter.byteCount(stats.fileSizeBytes))
                        .font(.body.weight(.semibold).monospacedDigit())
                }
                LabeledContent("Total Records") {
                    Text("\(stats.totalEvents.formatted())")
                        .monospacedDigit()
                }
                LabeledContent("Breakdown") {
                    HStack(spacing: 10) {
                        Text("Apps: \((stats.counts[.activity] ?? 0).formatted())")
                        Text("Text: \((stats.counts[.edit] ?? 0).formatted())")
                        Text("OCR: \((stats.counts[.ocr] ?? 0).formatted())")
                        Text("Files: \((stats.counts[.file] ?? 0).formatted())")
                    }
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                }
                LabeledContent("AI Reports") {
                    Text("\(stats.readyReports) ready / \(stats.totalReports) total")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                HStack {
                    Button {
                        model.revealDataFolder()
                    } label: {
                        Label("Reveal Data Folder in Finder", systemImage: "folder")
                    }
                    Button {
                        model.refreshDatabaseStats()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                }
            }

            Section("Danger Zone") {
                Text("All activity, text edits, OCR, file records, and generated reports are stored locally on this Mac. Exported Markdown files are independent copies.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Delete All Records…", role: .destructive) { confirmingClear = true }
            }
        }
        .formStyle(.grouped)
        .onAppear(perform: model.refreshDatabaseStats)
        .confirmationDialog("Delete your entire DaySpool journal?", isPresented: $confirmingClear) {
            Button("Delete All and Pause", role: .destructive, action: model.clearJournal)
        } message: {
            Text("All recorded activity, text edits, OCR, file history, and generated reports will be permanently removed. Exported Markdown files are kept.")
        }
    }

    // MARK: - Helpers

    private func chooseCodex() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.prompt = "Choose"
        panel.directoryURL = model.codexExecutable?.deletingLastPathComponent()
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.selectCodex(at: url.path)
        }
    }

    private func appRows(_ ids: Set<String>, remove: @escaping (String) -> Void) -> some View {
        ForEach(ids.sorted(), id: \.self) { id in
            let displayName: String = {
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) {
                    return FileManager.default.displayName(atPath: url.path)
                }
                return id
            }()
            HStack(spacing: 10) {
                AppIconView(bundleID: id, appName: displayName, size: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(displayName)
                        .font(.callout)
                    if displayName != id {
                        Text(id)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                Button(role: .destructive) { remove(id) } label: {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Remove \(displayName)")
            }
        }
    }

    private func excludeApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Exclude"
        panel.begin { response in
            guard response == .OK, let url = panel.url, let id = Bundle(url: url)?.bundleIdentifier else { return }
            model.excludedApps.insert(id)
        }
    }
}
