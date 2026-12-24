import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct PreferencesView: View {
    @Bindable var model: DaySpoolModel
    @State private var confirmingClear = false
    @State private var confirmingRegenerateKey = false
    @State private var showImportKeyField = false
    @State private var importKeyText = ""
    @State private var copiedSyncKey = false
    @State private var showingRulesSheet = false
    @State private var confirmingDuplicateAutoReports = false

    var body: some View {
        TabView {
            capture.tabItem { Label("Capture", systemImage: "record.circle") }
            reports.tabItem { Label("AI Reports", systemImage: "sparkles") }
            sync.tabItem { Label("Sync", systemImage: "arrow.triangle.2.circlepath.circle") }
            data.tabItem { Label("Privacy & Data", systemImage: "externaldrive") }
        }
        .padding(14)
        .frame(width: 670, height: 590)
    }

    // MARK: - Capture Tab

    private var capture: some View {
        Form {
            Section("Startup") {
                Toggle("Launch DaySpool at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                if model.launchAtLoginRequiresApproval {
                    HStack(spacing: 8) {
                        StatusPill(text: "Approval Required", icon: "exclamationmark.triangle.fill", tint: .orange)
                        Text("Allow DaySpool in System Settings → Login Items.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items", action: model.openLoginItemsSettings)
                            .controlSize(.small)
                    }
                }
                if let error = model.launchAtLoginError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            }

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
            Section("AI Provider") {
                Toggle("Enable automatic AI reports", isOn: Binding(
                    get: { model.codexEnabled },
                    set: { newValue in
                        if newValue && !model.codexEnabled && model.activeRemoteAutoReportPeer != nil {
                            confirmingDuplicateAutoReports = true
                        } else {
                            model.setCodexEnabled(newValue)
                        }
                    }
                ))

                if let remotePeer = model.activeRemoteAutoReportPeer {
                    let providerSuffix = remotePeer.reportProviderLabel.map { " (\($0))" } ?? ""
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: model.codexEnabled ? "exclamationmark.triangle.fill" : "info.circle.fill")
                            .foregroundStyle(model.codexEnabled ? .orange : .secondary)
                        Text(model.codexEnabled
                             ? "Both this Mac and \(remotePeer.deviceName)\(providerSuffix) have automatic AI reports enabled. Turn it off on one Mac to avoid duplicate runs and report overwrites."
                             : "\(remotePeer.deviceName)\(providerSuffix) is already generating automatic AI reports via Sync. Keeping it off on this Mac avoids duplicate runs.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        if model.codexEnabled {
                            Button("Turn Off Here") {
                                model.setCodexEnabled(false)
                            }
                            .controlSize(.mini)
                        }
                    }
                }

                Picker("Provider", selection: Binding(
                    get: { model.reportProviderKind },
                    set: { model.switchReportProvider($0) }
                )) {
                    ForEach(ReportProviderKind.allCases) { kind in
                        Text(kind.title).tag(kind)
                    }
                }

                LabeledContent("Status") {
                    if model.isProviderReady {
                        StatusPill(text: "Ready · \(model.activeProviderLabel)", icon: "checkmark.circle.fill", tint: .green)
                    } else if model.reportProviderKind.isCLI {
                        StatusPill(text: "Executable Not Found", icon: "xmark.circle.fill", tint: .red)
                    } else {
                        StatusPill(text: "Configuration Needed", icon: "exclamationmark.triangle.fill", tint: .orange)
                    }
                }

                if model.reportProviderKind.isCLI {
                    LabeledContent("Executable") {
                        Text(model.activeCLIExecutable?.path ?? "Not detected")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    HStack(spacing: 8) {
                        Button("Choose Executable…", action: chooseCLIExecutable)
                        if model.hasActiveCLIOverride {
                            Button("Use Auto-Detected") { model.selectCLIExecutable(at: "") }
                        }
                    }

                    LabeledContent("Model (Optional)") {
                        TextField("CLI default", text: $model.reportModel)
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 260)
                            .onSubmit { model.saveReportSettings() }
                    }

                    Text(cliDescription(for: model.reportProviderKind))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    if model.reportProviderKind == .openAICompatible {
                        LabeledContent("Quick Presets") {
                            HStack(spacing: 6) {
                                ForEach(OpenAIPreset.presets) { preset in
                                    Button(preset.name) {
                                        model.applyOpenAIPreset(preset)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }

                    LabeledContent("Base URL") {
                        TextField(model.reportProviderKind.defaultBaseURL, text: $model.reportBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                            .onSubmit { model.saveReportSettings() }
                    }

                    LabeledContent("Model") {
                        TextField(model.reportProviderKind.defaultModel, text: $model.reportModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                            .onSubmit { model.saveReportSettings() }
                    }

                    LabeledContent("API Key") {
                        SecureField(model.reportProviderKind == .openAICompatible ? "Stored in Keychain (optional for local Ollama)" : "Stored securely in macOS Keychain",
                                    text: $model.reportAPIKey)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { model.saveReportSettings() }
                    }

                    Text("API keys are stored securely in macOS Keychain (never in UserDefaults). Screenshots and your SQLite database always stay on this Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Button {
                        model.saveReportSettings()
                    } label: {
                        Text("Save Provider")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        model.testReportProvider()
                    } label: {
                        if model.testingProvider {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.mini)
                                Text("Testing…")
                            }
                        } else {
                            Label("Test Connection", systemImage: "bolt.horizontal.circle")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(model.testingProvider)
                }

                if let testMsg = model.providerTestMessage {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: model.providerTestSuccess == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(model.providerTestSuccess == true ? .green : .orange)
                        Text(testMsg)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }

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
                        model.generateManualDayReport(for: Date())
                    } label: {
                        Label("Summarize Today", systemImage: "sun.max")
                    }
                    .disabled(!model.codexEnabled || model.generating || !model.isProviderReady)

                    Button {
                        model.generateManualWeekReport(for: Date())
                    } label: {
                        Label("Summarize This Week", systemImage: "calendar")
                    }
                    .disabled(!model.codexEnabled || model.generating || !model.isProviderReady)

                    Button("Retry Pending", action: model.retryReports)
                        .disabled(!model.codexEnabled || model.generating || !model.isProviderReady)
                }

                Text("Daily summaries synthesize full-day activity directly with a 500 KB evidence budget and warn if anything is omitted. Weekly summaries synthesize your Daily reports.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Project Classification & Time Audit") {
                LabeledContent("Custom Tags & Rules") {
                    HStack(spacing: 8) {
                        Text("\(model.timeAuditConfig.tags.count) tags · \(model.timeAuditConfig.rules.count) rules · \(model.timeAuditConfig.memories.count) memories")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Manage…") {
                            showingRulesSheet = true
                        }
                        .controlSize(.small)
                    }
                }

                LabeledContent("Quick Work Keywords") {
                    TextField("Comma-separated keywords (e.g. CompanyApp, Q4 Roadmap, backend-api)",
                              text: $model.reportWorkKeywords, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...3)
                }

                LabeledContent("Quick Personal Keywords") {
                    TextField("Comma-separated keywords (e.g. SideProject, Blog, HomeLab)",
                              text: $model.reportPersonalKeywords, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(2...3)
                }

                Text("Custom tags, rules, black-box overrides, and AI Assistant memories automatically sync across Macs via encrypted folder sync and power exact time breakdowns.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showingRulesSheet) {
            TimeAuditRulesSheet(model: model)
        }
        .onAppear { model.refreshSyncPeers() }
        .confirmationDialog(
            "Another Mac Already Runs Automatic AI Reports",
            isPresented: $confirmingDuplicateAutoReports
        ) {
            Button("Keep Off (Recommended)", role: .cancel) {}
            Button("Enable on This Mac Anyway") {
                model.setCodexEnabled(true)
            }
        } message: {
            if let peer = model.activeRemoteAutoReportPeer {
                Text("\(peer.deviceName) currently has automatic AI reports enabled and synced. Running automatic reports on two Macs at once can waste AI quota and overwrite fresher summaries.")
            } else {
                Text("Another synced Mac already has automatic AI reports enabled.")
            }
        }
        .onChange(of: model.reportLanguage) { model.saveReportSettings() }
        .onChange(of: model.reportWorkKeywords) { model.saveProjectCategoryRules() }
        .onChange(of: model.reportPersonalKeywords) { model.saveProjectCategoryRules() }
    }

    // MARK: - Sync Tab

    private var sync: some View {
        Form {
            Section("Encrypted Folder Sync") {
                Toggle("Enable multi-device folder sync", isOn: Binding(
                    get: { model.syncEnabled },
                    set: { model.setSyncEnabled($0) }
                ))

                LabeledContent("Status") {
                    HStack(spacing: 8) {
                        if model.syncing {
                            ProgressView().controlSize(.small)
                            Text("Syncing…")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else if model.syncEnabled {
                            StatusPill(text: "Active", icon: "checkmark.circle.fill", tint: .green)
                        } else if !model.syncHasKey {
                            StatusPill(text: "Key Required", icon: "key.fill", tint: .orange)
                        } else if model.syncFolderPath.isEmpty {
                            StatusPill(text: "Folder Needed", icon: "folder.badge.questionmark", tint: .secondary)
                        } else {
                            StatusPill(text: "Off", tint: .secondary)
                        }

                        if let summary = model.lastSyncSummary {
                            Text(summary)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let lastSync = model.lastSyncAt {
                            Text(lastSync.formatted(date: .omitted, time: .shortened))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                LabeledContent("Sync Folder") {
                    Text(model.syncFolderPath.isEmpty ? "Not selected" : model.syncFolderPath)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(model.syncFolderPath.isEmpty ? .tertiary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                HStack(spacing: 8) {
                    Button("Choose Folder…", action: chooseSyncFolder)
                    if !model.syncFolderPath.isEmpty {
                        Button("Reveal in Finder", action: model.revealSyncFolder)
                        Button("Clear") { model.setSyncFolder("") }
                    }
                    Spacer()
                    Button {
                        model.syncNow()
                    } label: {
                        Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(model.syncing || model.syncFolderPath.isEmpty || !model.syncHasKey)
                }

                LabeledContent("This Mac") {
                    TextField("Device Name", text: $model.syncDeviceName)
                        .textFieldStyle(.roundedBorder)
                        .frame(maxWidth: 240)
                        .onSubmit { model.saveSyncScopeSettings() }
                }

                Text("Pick any folder synced by iCloud Drive, Syncthing, Dropbox, or a mounted NAS. DaySpool never puts journal.sqlite in this folder—each Mac writes only ChaCha20-Poly1305 encrypted per-device delta chunks.")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if let error = model.syncError {
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                        Text(error)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Dismiss") { model.syncError = nil }
                            .controlSize(.mini)
                    }
                }
            }

            Section("End-to-End Encryption Key") {
                LabeledContent("Sync Key") {
                    HStack(spacing: 8) {
                        if model.syncHasKey {
                            StatusPill(text: "Key Ready", icon: "lock.fill", tint: .green)
                            if let fp = model.syncKeyFingerprint {
                                Text(fp)
                                    .font(.system(.caption, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .help("Non-secret key fingerprint. Verify all your Macs show the same fingerprint.")
                            }
                        } else {
                            StatusPill(text: "Not Set", icon: "lock.open", tint: .orange)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button("Generate New Key") {
                        if model.syncHasKey {
                            confirmingRegenerateKey = true
                        } else {
                            model.generateSyncKey()
                        }
                    }
                    if model.syncHasKey {
                        Button {
                            if model.copySyncKeyToPasteboard() {
                                copiedSyncKey = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                                    copiedSyncKey = false
                                }
                            }
                        } label: {
                            Label(copiedSyncKey ? "Copied" : "Copy Key",
                                  systemImage: copiedSyncKey ? "checkmark" : "doc.on.doc")
                        }
                    }
                    Button(showImportKeyField ? "Hide Import" : "Import Key…") {
                        showImportKeyField.toggle()
                        importKeyText = ""
                    }
                }

                if showImportKeyField {
                    HStack(spacing: 8) {
                        SecureField("Paste dskey1:… from another Mac", text: $importKeyText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(.caption, design: .monospaced))
                        Button("Save Key") {
                            if model.importSyncKey(importKeyText) {
                                importKeyText = ""
                                showImportKeyField = false
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(importKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Text("Stored securely in your macOS Keychain. Paste the exact same key on your other Macs so they can decrypt each other's chunks.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("What to Sync") {
                Toggle("Include typed text edits & screen OCR", isOn: $model.syncIncludeTextAndOCR)
                Toggle("Include generated AI reports", isOn: $model.syncIncludeReports)
                Text("App activity & timeline always sync when enabled. Local File Activity stays on this Mac. Private keys, tokens, and passwords are redacted before encryption.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if !model.syncPeers.isEmpty {
                Section("Devices in Sync Folder") {
                    ForEach(model.syncPeers) { peer in
                        HStack(spacing: 10) {
                            Image(systemName: "laptopcomputer")
                                .foregroundStyle(.secondary)
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(peer.deviceName)
                                        .font(.callout.weight(.medium))
                                    if peer.isCurrentDevice {
                                        StatusPill(text: "This Mac", tint: .blue)
                                    }
                                    if peer.autoReportsEnabled {
                                        StatusPill(
                                            text: peer.reportProviderLabel.map { "Auto Reports · \($0)" } ?? "Auto Reports",
                                            icon: "sparkles",
                                            tint: .indigo
                                        )
                                    }
                                }
                                Text("Key \(peer.keyFingerprint) · updated \(peer.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            StatusPill(
                                text: peer.keyMatches ? "Key Match" : "Different Key",
                                icon: peer.keyMatches ? "checkmark.shield.fill" : "exclamationmark.shield.fill",
                                tint: peer.keyMatches ? .green : .red
                            )
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { model.refreshSyncKeyStatus() }
        .onChange(of: model.syncIncludeTextAndOCR) { model.saveSyncScopeSettings() }
        .onChange(of: model.syncIncludeReports) { model.saveSyncScopeSettings() }
        .confirmationDialog("Replace your existing Sync Key?", isPresented: $confirmingRegenerateKey) {
            Button("Generate New Key", role: .destructive) { model.generateSyncKey() }
        } message: {
            Text("Other Macs using the old key will not be able to decrypt new chunks until you copy the new key over.")
        }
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

    private func chooseSyncFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Choose Sync Folder"
        if !model.syncFolderPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: model.syncFolderPath, isDirectory: true)
        }
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.setSyncFolder(url.path)
        }
    }

    private func cliDescription(for kind: ReportProviderKind) -> String {
        switch kind {
        case .codexCLI:
            "Uses your existing `codex login` session in read-only ephemeral mode with tools and web search disabled."
        case .claudeCLI:
            "Uses your existing `claude` CLI login in restricted `--print` mode with tools disabled and no saved session."
        case .agyCLI:
            "Uses your existing `agy login` session in sandboxed read-only `--print` mode with slash commands disabled."
        default:
            ""
        }
    }

    private func chooseCLIExecutable() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.prompt = "Choose"
        panel.directoryURL = model.activeCLIExecutable?.deletingLastPathComponent()
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            model.selectCLIExecutable(at: url.path)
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
