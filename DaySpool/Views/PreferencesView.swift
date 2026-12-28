import AppKit
import SwiftUI
import UniformTypeIdentifiers

private enum SettingsCategory: String, CaseIterable, Identifiable {
    case capture
    case reports
    case sync
    case data

    var id: String { rawValue }

    var title: String {
        switch self {
        case .capture: "Capture"
        case .reports: "AI Reports"
        case .sync: "Sync"
        case .data: "Privacy & Data"
        }
    }

    var detail: String {
        switch self {
        case .capture: "Permissions, recording channels, startup behavior, and app exclusions."
        case .reports: "Synced summary host, report language, tags, and this Mac’s local AI engine."
        case .sync: "End-to-end encrypted multi-Mac folder sync and connected devices."
        case .data: "Local SQLite journal statistics, folder access, and destructive reset."
        }
    }

    var systemImage: String {
        switch self {
        case .capture: "record.circle"
        case .reports: "sparkles"
        case .sync: "arrow.triangle.2.circlepath.circle"
        case .data: "externaldrive"
        }
    }
}

struct PreferencesView: View {
    @Bindable var model: DaySpoolModel
    @Environment(\.colorScheme) private var colorScheme
    @SceneStorage("DaySpool.Settings.SelectedCategory") private var selectedCategoryRaw = SettingsCategory.capture.rawValue
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    @State private var hoveredCategory: SettingsCategory?
    @State private var showSidebarEntrance = false
    @State private var showPaneEntrance = false

    @State private var confirmingClear = false
    @State private var confirmingRegenerateKey = false
    @State private var showImportKeyField = false
    @State private var importKeyText = ""
    @State private var copiedSyncKey = false
    @State private var showingRulesSheet = false

    private var activeCategory: SettingsCategory {
        SettingsCategory(rawValue: selectedCategoryRaw) ?? .capture
    }

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            settingsSidebar
        } detail: {
            settingsDetailPane
        }
        .navigationSplitViewStyle(.balanced)
        .frame(width: 780, height: 620)
        .sheet(isPresented: $showingRulesSheet) {
            TimeAuditRulesSheet(model: model)
                .dayspoolAppTypography()
        }
    }

    // MARK: - Vupilo-Style Matte Settings Sidebar

    private var settingsSidebar: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 2) {
                Text("PREFERENCES")
                    .font(.dayspool(size: 10.5, weight: .semibold))
                    .tracking(0.8)
                    .foregroundStyle(DaySpoolSidebarMetrics.sectionHeaderColor(for: colorScheme))
                    .padding(.horizontal, DaySpoolSidebarMetrics.rowHorizontalPadding)
                    .padding(.top, 8)
                    .padding(.bottom, 4)

                ForEach(Array(SettingsCategory.allCases.enumerated()), id: \.element.id) { index, category in
                    settingsSidebarRow(for: category, revealIndex: index)
                }
            }
            .padding(.horizontal, DaySpoolSidebarMetrics.outerHorizontalInset)
            .padding(.top, 4)
            .padding(.bottom, 16)
        }
        .background(DaySpoolPalette.sidebarBackground(for: colorScheme).ignoresSafeArea())
        .navigationTitle("Settings")
        .navigationSplitViewColumnWidth(min: 186, ideal: 204, max: 230)
        .task {
            guard !showSidebarEntrance else { return }
            try? await Task.sleep(for: .milliseconds(35))
            guard !Task.isCancelled else { return }
            showSidebarEntrance = true
        }
    }

    private func settingsSidebarRow(for category: SettingsCategory, revealIndex: Int) -> some View {
        let isSelected = activeCategory == category
        let isHovered = hoveredCategory == category
        let shape = Capsule(style: .continuous)

        return Button {
            withAnimation(DaySpoolMotion.stateChange) {
                selectedCategoryRaw = category.rawValue
            }
        } label: {
            HStack(spacing: DaySpoolSidebarMetrics.iconLabelSpacing) {
                Image(systemName: category.systemImage)
                    .font(.dayspool(size: 13.5, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(
                        isSelected
                            ? DaySpoolPalette.primaryInk(for: colorScheme)
                            : DaySpoolSidebarMetrics.unselectedIconColor(for: colorScheme)
                    )
                    .frame(width: DaySpoolSidebarMetrics.iconWidth)

                Text(category.title)
                    .font(.dayspool(size: 13.5, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(
                        isSelected
                            ? DaySpoolPalette.primaryInk(for: colorScheme)
                            : Color.primary.opacity(0.84)
                    )
                    .lineLimit(1)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, DaySpoolSidebarMetrics.rowHorizontalPadding)
            .padding(.vertical, DaySpoolSidebarMetrics.rowVerticalPadding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if isSelected {
                    shape
                        .fill(
                            colorScheme == .dark
                                ? Color.white.opacity(0.11)
                                : DaySpoolPalette.surfaceBackground(for: colorScheme)
                        )
                        .shadow(
                            color: .black.opacity(colorScheme == .dark ? 0.28 : 0.055),
                            radius: 2.5,
                            y: 1
                        )
                } else if isHovered {
                    shape.fill(DaySpoolPalette.subtleSurface(for: colorScheme))
                }
            }
            .overlay {
                if isSelected {
                    shape.strokeBorder(
                        colorScheme == .dark
                            ? Color.white.opacity(0.10)
                            : Color.black.opacity(0.075),
                        lineWidth: DaySpoolRadius.hairline
                    )
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            withAnimation(DaySpoolMotion.hover) {
                if hovering {
                    hoveredCategory = category
                } else if hoveredCategory == category {
                    hoveredCategory = nil
                }
            }
        }
        .staggeredCardEntrance(
            isShowing: showSidebarEntrance,
            index: revealIndex,
            baseOffset: 8,
            offsetIncrement: 6,
            scale: 0.992,
            duration: 0.38,
            bounce: 0.14,
            delayStep: 0.02
        )
    }

    // MARK: - Detail Pane

    private var settingsDetailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Category Hero Header Card (Vupilo Pattern)
                SurfaceCard(padding: 16, cornerRadius: DaySpoolRadius.panel) {
                    HStack(spacing: 14) {
                        DaySpoolIconTile(systemImage: activeCategory.systemImage, size: .large)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(activeCategory.title)
                                .font(.dayspool(size: 16, weight: .bold))
                                .tracking(-0.25)
                            Text(activeCategory.detail)
                                .font(.dayspool(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .staggeredCardEntrance(isShowing: showPaneEntrance, index: 0, baseOffset: 10, offsetIncrement: 10, duration: 0.38, bounce: 0.16)

                switch activeCategory {
                case .capture:
                    captureContent
                case .reports:
                    reportsContent
                case .sync:
                    syncContent
                case .data:
                    dataContent
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(DaySpoolPalette.canvasBackground(for: colorScheme).ignoresSafeArea())
        .navigationTitle(activeCategory.title)
        .task(id: activeCategory) {
            showPaneEntrance = false
            try? await Task.sleep(for: .milliseconds(20))
            guard !Task.isCancelled else { return }
            showPaneEntrance = true
        }
    }

    // MARK: - Reusable Settings Section & Row

    private func settingsSection<Content: View>(
        _ title: String,
        index: Int,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.dayspool(size: 10.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            SurfaceCard(padding: 16, cornerRadius: DaySpoolRadius.card) {
                VStack(alignment: .leading, spacing: 12) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .staggeredCardEntrance(isShowing: showPaneEntrance, index: index, baseOffset: 12, offsetIncrement: 10, duration: 0.40, bounce: 0.16)
    }

    private var rowDivider: some View {
        Rectangle()
            .fill(DaySpoolPalette.hairline(for: colorScheme))
            .frame(height: 0.75)
    }

    // MARK: - Capture Tab

    private var captureContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsSection("Startup", index: 1) {
                Toggle("Launch DaySpool at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
                .toggleStyle(.switch)

                if model.launchAtLoginRequiresApproval {
                    HStack(spacing: 8) {
                        StatusPill(text: "Approval Required", icon: "exclamationmark.triangle.fill", tone: .warning)
                        Text("Allow DaySpool in System Settings → Login Items.")
                            .font(.dayspool(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Open Login Items", action: model.openLoginItemsSettings)
                            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                            .controlSize(.mini)
                    }
                }
                if let error = model.launchAtLoginError {
                    Text(error)
                        .font(.dayspool(size: 11.5))
                        .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                }
            }

            settingsSection("Permissions", index: 2) {
                HStack {
                    Text(AccessibilityReader.permissionName)
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    StatusPill(
                        text: model.accessibilityGranted ? "Granted" : "Not Granted",
                        icon: model.accessibilityGranted ? nil : "exclamationmark.triangle.fill",
                        tone: model.accessibilityGranted ? .active : .warning
                    )
                    if !model.accessibilityGranted {
                        Button("Grant…", action: model.requestAccessibility)
                            .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                            .controlSize(.mini)
                        Button("System Settings", action: model.openAccessibilitySettings)
                            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                            .controlSize(.mini)
                    }
                }

                rowDivider

                HStack {
                    Text("Screen Recording")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    StatusPill(
                        text: model.screenGranted ? "Granted" : (model.ocrEnabled ? "Required for OCR" : "Optional"),
                        icon: model.screenGranted ? nil : "camera.viewfinder",
                        tone: model.screenGranted ? .active : (model.ocrEnabled ? .warning : .neutral)
                    )
                    if !model.screenGranted {
                        Button("Grant…", action: model.requestScreenRecording)
                            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                            .controlSize(.mini)
                    }
                }
            }

            settingsSection("Capture Channels", index: 3) {
                Toggle("Record text edits in supported apps", isOn: $model.textEnabled)
                    .toggleStyle(.switch)
                rowDivider
                Toggle("Read text from focused window screenshots (OCR)", isOn: $model.ocrEnabled)
                    .toggleStyle(.switch)
                rowDivider
                Toggle("Record and summarize file changes", isOn: Binding(
                    get: { model.filesEnabled }, set: model.setFileActivityEnabled
                ))
                .toggleStyle(.switch)

                Text("Screenshots used for OCR are processed strictly in memory and never saved to disk. File Activity ignores build caches and hidden dev directories, and never reads file contents.")
                    .font(.dayspool(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
            }

            settingsSection("Excluded Apps", index: 4) {
                if model.excludedApps.isEmpty {
                    Text("No custom excluded apps. Password managers and secure fields are excluded automatically.")
                        .font(.dayspool(size: 12.5))
                        .foregroundStyle(.secondary)
                } else {
                    VStack(spacing: 8) {
                        appRows(model.excludedApps) { model.excludedApps.remove($0) }
                    }
                }

                Button {
                    excludeApp()
                } label: {
                    Label("Add Excluded App…", systemImage: "plus")
                }
                .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                .controlSize(.small)
            }
        }
        .onChange(of: model.textEnabled) { model.applyCaptureSettings() }
        .onChange(of: model.ocrEnabled) { model.applyCaptureSettings() }
        .onChange(of: model.excludedApps) { model.applyCaptureSettings() }
        .onAppear(perform: model.refreshPermissions)
    }

    // MARK: - AI Reports Tab

    private var reportsContent: some View {
        let eligiblePeers = model.syncPeers.filter(\.keyMatches)
        let isSyncedMultiMac = model.isMultiDeviceSyncActive
        let remoteHost = model.remoteSummaryHostPeer

        return VStack(alignment: .leading, spacing: 16) {
            settingsSection(isSyncedMultiMac ? "Summary Settings · Synced Across Macs" : "Automatic Summaries", index: 1) {
                if isSyncedMultiMac {
                    HStack {
                        Text("Auto-Summary Host")
                            .font(.dayspool(size: 13, weight: .medium))
                        Spacer()
                        Picker("Auto-Summary Host", selection: Binding<String>(
                            get: { model.summaryHostDeviceID ?? "" },
                            set: { newValue in
                                model.setSummaryHost(deviceID: newValue.isEmpty ? nil : newValue)
                            }
                        )) {
                            Text("Off (Manual Only)").tag("")
                            ForEach(eligiblePeers) { peer in
                                Text(peer.isCurrentDevice ? "\(peer.deviceName) (This Mac)" : peer.deviceName)
                                    .tag(peer.deviceID)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 240)
                    }

                    if let remoteHost {
                        let providerSuffix = remoteHost.reportProviderLabel.map { " · \($0)" } ?? ""
                        HStack(alignment: .top, spacing: 8) {
                            Circle()
                                .fill(DaySpoolPalette.recordingEmerald)
                                .frame(width: 6.5, height: 6.5)
                                .padding(.top, 4)
                            Text("Scheduled daily & weekly reports run automatically on \(remoteHost.deviceName)\(providerSuffix) and sync here. Changes in this section apply to the host automatically.")
                                .font(.dayspool(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineSpacing(2)
                        }
                    } else if model.codexEnabled {
                        Text("Scheduled daily & weekly reports run automatically on this Mac using the local AI engine below, then sync to your other Macs.")
                            .font(.dayspool(size: 11.5))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Automatic scheduled summaries are off across all synced Macs. You can still generate reports on demand anytime.")
                            .font(.dayspool(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Toggle("Enable automatic daily & weekly summaries", isOn: Binding(
                        get: { model.codexEnabled },
                        set: { model.setCodexEnabled($0) }
                    ))
                    .toggleStyle(.switch)
                }

                rowDivider

                HStack {
                    Text("Report Language")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    Picker("Report Language", selection: Binding(
                        get: { model.reportLanguage },
                        set: { model.setReportLanguage($0) }
                    )) {
                        ForEach(["Auto", "English", "Simplified Chinese", "Traditional Chinese"], id: \.self) {
                            Text($0).tag($0)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                }

                rowDivider

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tags, Rules & Memory")
                            .font(.dayspool(size: 13, weight: .medium))
                        Text("\(model.timeAuditConfig.tags.count) tags · \(model.timeAuditConfig.rules.count) rules · \(model.timeAuditConfig.memories.count) memories")
                            .font(.dayspool(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Manage…") {
                        showingRulesSheet = true
                    }
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.small)
                }
            }

            settingsSection("This Mac’s AI Engine · Local Only", index: 2) {
                Text(remoteHost != nil
                     ? "Local to this Mac only — powers Assistant chat and on-demand manual summaries here. Scheduled reports use \(remoteHost!.deviceName)’s engine."
                     : "Local to this Mac — powers scheduled summaries (when this Mac is the host), manual summaries, and Assistant chat.")
                    .font(.dayspool(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)

                HStack {
                    Text("Provider")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    Picker("Provider", selection: Binding(
                        get: { model.reportProviderKind },
                        set: { model.switchReportProvider($0) }
                    )) {
                        ForEach(ReportProviderKind.allCases) { kind in
                            Text(kind.title).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 240)
                }

                rowDivider

                HStack {
                    Text("Status")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    if model.isProviderReady {
                        StatusPill(text: "Ready · \(model.activeProviderLabel)", tone: .active)
                    } else if model.reportProviderKind.isCLI {
                        StatusPill(text: "Executable Not Found", icon: "xmark.circle.fill", tone: .error)
                    } else {
                        StatusPill(text: "Configuration Needed", icon: "exclamationmark.triangle.fill", tone: .warning)
                    }
                }

                rowDivider

                if model.reportProviderKind.isCLI {
                    HStack {
                        Text("Executable")
                            .font(.dayspool(size: 13, weight: .medium))
                        Spacer(minLength: 12)
                        Text(model.activeCLIExecutable?.path ?? "Not detected")
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                    }

                    HStack(spacing: 8) {
                        Button("Choose Executable…", action: chooseCLIExecutable)
                            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                            .controlSize(.small)
                        if model.hasActiveCLIOverride {
                            Button("Use Auto-Detected") { model.selectCLIExecutable(at: "") }
                                .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                                .controlSize(.small)
                        }
                    }

                    rowDivider

                    HStack {
                        Text("Model (Optional)")
                            .font(.dayspool(size: 13, weight: .medium))
                        Spacer()
                        TextField("CLI default", text: $model.reportModel)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 240)
                            .onSubmit { model.saveReportSettings() }
                    }

                    Text(cliDescription(for: model.reportProviderKind))
                        .font(.dayspool(size: 11.5))
                        .foregroundStyle(.secondary)
                } else {
                    if model.reportProviderKind == .openAICompatible {
                        HStack {
                            Text("Quick Presets")
                                .font(.dayspool(size: 13, weight: .medium))
                            Spacer()
                            HStack(spacing: 6) {
                                ForEach(OpenAIPreset.presets) { preset in
                                    Button(preset.name) {
                                        model.applyOpenAIPreset(preset)
                                    }
                                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                                    .controlSize(.mini)
                                }
                            }
                        }
                        rowDivider
                    }

                    HStack {
                        Text("Base URL")
                            .font(.dayspool(size: 13, weight: .medium))
                        Spacer()
                        TextField(model.reportProviderKind.defaultBaseURL, text: $model.reportBaseURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 300)
                            .onSubmit { model.saveReportSettings() }
                    }

                    HStack {
                        Text("Model")
                            .font(.dayspool(size: 13, weight: .medium))
                        Spacer()
                        TextField(model.reportProviderKind.defaultModel, text: $model.reportModel)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                            .frame(width: 300)
                            .onSubmit { model.saveReportSettings() }
                    }

                    HStack {
                        Text("API Key")
                            .font(.dayspool(size: 13, weight: .medium))
                        Spacer()
                        SecureField(
                            model.reportProviderKind == .openAICompatible ? "Optional for local Ollama" : "Stored in Keychain",
                            text: $model.reportAPIKey
                        )
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 300)
                        .onSubmit { model.saveReportSettings() }
                    }

                    Text("API keys are stored securely in macOS Keychain on this Mac (never synced or written to UserDefaults).")
                        .font(.dayspool(size: 11.5))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button("Save Provider") { model.saveReportSettings() }
                        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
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
                    .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                    .controlSize(.small)
                    .disabled(model.testingProvider)
                }

                if let testMsg = model.providerTestMessage {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: model.providerTestSuccess == true ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(model.providerTestSuccess == true ? DaySpoolPalette.recordingEmerald : DaySpoolPalette.warningInk(for: colorScheme))
                        Text(testMsg)
                            .font(.dayspool(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                }

                if let message = model.statusMessage {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                        Text(message)
                            .font(.dayspool(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Dismiss") { model.dismissStatusMessage() }
                            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                            .controlSize(.mini)
                    }
                }

                rowDivider

                HStack(spacing: 8) {
                    Button {
                        model.generateManualDayReport(for: Date())
                    } label: {
                        Label("Summarize Today", systemImage: "sun.max")
                    }
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.small)
                    .disabled(model.generating || !model.isProviderReady)

                    Button {
                        model.generateManualWeekReport(for: Date())
                    } label: {
                        Label("Summarize This Week", systemImage: "calendar")
                    }
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.small)
                    .disabled(model.generating || !model.isProviderReady)

                    if model.codexEnabled {
                        Button("Retry Pending", action: model.retryReports)
                            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                            .controlSize(.small)
                            .disabled(model.generating || !model.isProviderReady)
                    }
                }
            }
        }
        .onAppear { model.refreshSyncPeers() }
    }

    // MARK: - Sync Tab

    private var syncContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            settingsSection("Encrypted Folder Sync", index: 1) {
                Toggle("Enable multi-device folder sync", isOn: Binding(
                    get: { model.syncEnabled },
                    set: { model.setSyncEnabled($0) }
                ))
                .toggleStyle(.switch)

                rowDivider

                HStack {
                    Text("Status")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    HStack(spacing: 8) {
                        if model.syncing {
                            ProgressView().controlSize(.small)
                            Text("Syncing…")
                                .font(.dayspool(size: 12))
                                .foregroundStyle(.secondary)
                        } else if model.syncEnabled {
                            StatusPill(text: "Active", tone: .active)
                        } else if !model.syncHasKey {
                            StatusPill(text: "Key Required", icon: "key.fill", tone: .warning)
                        } else if model.syncFolderPath.isEmpty {
                            StatusPill(text: "Folder Needed", icon: "folder.badge.questionmark", tone: .neutral)
                        } else {
                            StatusPill(text: "Off", tone: .neutral)
                        }
                        if let summary = model.lastSyncSummary {
                            Text(summary)
                                .font(.dayspool(size: 11.5))
                                .foregroundStyle(.secondary)
                        }
                        if let lastSync = model.lastSyncAt {
                            Text(lastSync.formatted(date: .omitted, time: .shortened))
                                .font(.dayspool(size: 11.5))
                                .monospacedDigit()
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                rowDivider

                HStack {
                    Text("Sync Folder")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer(minLength: 12)
                    Text(model.syncFolderPath.isEmpty ? "Not selected" : model.syncFolderPath)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(model.syncFolderPath.isEmpty ? .tertiary : .secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }

                HStack(spacing: 8) {
                    Button("Choose Folder…", action: chooseSyncFolder)
                        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                        .controlSize(.small)
                    if !model.syncFolderPath.isEmpty {
                        Button("Reveal in Finder", action: model.revealSyncFolder)
                            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                            .controlSize(.small)
                        Button("Clear") { model.setSyncFolder("") }
                            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                            .controlSize(.small)
                    }
                    Spacer()
                    Button {
                        model.syncNow()
                    } label: {
                        Label("Sync Now", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                    .controlSize(.small)
                    .disabled(model.syncing || model.syncFolderPath.isEmpty || !model.syncHasKey)
                }

                rowDivider

                HStack {
                    Text("This Mac")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    TextField("Device Name", text: $model.syncDeviceName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 240)
                        .onSubmit { model.saveSyncScopeSettings() }
                }

                Text("Pick any folder synced by iCloud Drive, Syncthing, Dropbox, or a mounted NAS. Each Mac writes only ChaCha20-Poly1305 encrypted per-device delta chunks.")
                    .font(.dayspool(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)

                if let error = model.syncError {
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(DaySpoolPalette.warningInk(for: colorScheme))
                        Text(error)
                            .font(.dayspool(size: 11.5))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Dismiss") { model.syncError = nil }
                            .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                            .controlSize(.mini)
                    }
                }
            }

            settingsSection("End-to-End Encryption Key", index: 2) {
                HStack {
                    Text("Sync Key")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    if model.syncHasKey {
                        StatusPill(text: "Key Ready", tone: .active)
                        if let fp = model.syncKeyFingerprint {
                            Text(fp)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }
                    } else {
                        StatusPill(text: "Not Set", icon: "lock.open", tone: .warning)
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
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.small)

                    if model.syncHasKey {
                        Button {
                            if model.copySyncKeyToPasteboard() {
                                copiedSyncKey = true
                                DispatchQueue.main.asyncAfter(deadline: .now() + 2) { copiedSyncKey = false }
                            }
                        } label: {
                            Label(copiedSyncKey ? "Copied" : "Copy Key",
                                  systemImage: copiedSyncKey ? "checkmark" : "doc.on.doc")
                        }
                        .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                        .controlSize(.small)
                    }

                    Button(showImportKeyField ? "Hide Import" : "Import Key…") {
                        withAnimation(DaySpoolMotion.stateChange) {
                            showImportKeyField.toggle()
                            importKeyText = ""
                        }
                    }
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.small)
                }

                if showImportKeyField {
                    HStack(spacing: 8) {
                        SecureField("Paste dskey1:… from another Mac", text: $importKeyText)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                        Button("Save Key") {
                            if model.importSyncKey(importKeyText) {
                                importKeyText = ""
                                showImportKeyField = false
                            }
                        }
                        .buttonStyle(DaySpoolPrimaryPillButtonStyle())
                        .controlSize(.small)
                        .disabled(importKeyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Text("Stored securely in macOS Keychain. Paste the exact same key on your other Macs so they can decrypt each other’s chunks.")
                    .font(.dayspool(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            settingsSection("What to Sync", index: 3) {
                Toggle("Include typed text edits & screen OCR", isOn: $model.syncIncludeTextAndOCR)
                    .toggleStyle(.switch)
                rowDivider
                Toggle("Include generated AI reports", isOn: $model.syncIncludeReports)
                    .toggleStyle(.switch)
                Text("App activity & timeline always sync when enabled. Local File Activity stays on this Mac. Secrets and passwords are redacted before encryption.")
                    .font(.dayspool(size: 11.5))
                    .foregroundStyle(.secondary)
            }

            if !model.syncPeers.isEmpty {
                settingsSection("Devices in Sync Folder", index: 4) {
                    ForEach(Array(model.syncPeers.enumerated()), id: \.element.id) { idx, peer in
                        HStack(spacing: 11) {
                            DaySpoolIconTile(systemImage: "laptopcomputer", size: .compact)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(peer.deviceName)
                                        .font(.dayspool(size: 13, weight: .semibold))
                                    if peer.isCurrentDevice {
                                        StatusPill(text: "This Mac", tone: .ink)
                                    }
                                    if peer.autoReportsEnabled {
                                        StatusPill(
                                            text: peer.reportProviderLabel.map { "Auto Reports · \($0)" } ?? "Auto Reports",
                                            icon: "sparkles",
                                            tone: .neutral
                                        )
                                    }
                                }
                                Text("Key \(peer.keyFingerprint) · updated \(peer.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(.tertiary)
                            }
                            Spacer()
                            StatusPill(
                                text: peer.keyMatches ? "Key Match" : "Different Key",
                                icon: peer.keyMatches ? nil : "exclamationmark.shield.fill",
                                tone: peer.keyMatches ? .active : .error
                            )
                        }
                        if idx < model.syncPeers.count - 1 {
                            rowDivider
                        }
                    }
                }
            }
        }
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

    private var dataContent: some View {
        let stats = model.databaseStats
        return VStack(alignment: .leading, spacing: 16) {
            settingsSection("Local Journal Storage", index: 1) {
                HStack {
                    Text("Database Size")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    Text(DurationFormatter.byteCount(stats.fileSizeBytes))
                        .font(.dayspool(size: 13.5, weight: .semibold))
                        .monospacedDigit()
                }
                rowDivider
                HStack {
                    Text("Total Records")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    Text("\(stats.totalEvents.formatted())")
                        .font(.dayspool(size: 13, weight: .medium))
                        .monospacedDigit()
                }
                rowDivider
                HStack {
                    Text("Breakdown")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    HStack(spacing: 10) {
                        Text("Apps: \((stats.counts[.activity] ?? 0).formatted())")
                        Text("Text: \((stats.counts[.edit] ?? 0).formatted())")
                        Text("OCR: \((stats.counts[.ocr] ?? 0).formatted())")
                        Text("Files: \((stats.counts[.file] ?? 0).formatted())")
                    }
                    .font(.dayspool(size: 11.5))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                }
                rowDivider
                HStack {
                    Text("AI Reports")
                        .font(.dayspool(size: 13, weight: .medium))
                    Spacer()
                    Text("\(stats.readyReports) ready / \(stats.totalReports) total")
                        .font(.dayspool(size: 12.5))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    Button {
                        model.revealDataFolder()
                    } label: {
                        Label("Reveal Data Folder in Finder", systemImage: "folder")
                    }
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.small)

                    Button {
                        model.refreshDatabaseStats()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(DaySpoolSecondaryPillButtonStyle())
                    .controlSize(.small)
                }
            }

            settingsSection("Danger Zone", index: 2) {
                Text("All activity, text edits, OCR, file records, and generated reports are stored locally on this Mac. Exported Markdown files are independent copies.")
                    .font(.dayspool(size: 12))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)

                Button(role: .destructive) {
                    confirmingClear = true
                } label: {
                    Label("Delete All Records…", systemImage: "trash")
                }
                .buttonStyle(DaySpoolDestructivePillButtonStyle())
                .controlSize(.small)
            }
        }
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
                        .font(.dayspool(size: 13, weight: .medium))
                    if displayName != id {
                        Text(id)
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(.tertiary)
                    }
                }
                Spacer()
                Button(role: .destructive) { remove(id) } label: {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove \(displayName)")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(DaySpoolPalette.subtleSurface(for: colorScheme), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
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
