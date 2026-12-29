import ApplicationServices
import AppKit
import CoreGraphics
import Foundation
import Observation
import ServiceManagement

enum SidebarSection: Hashable, Identifiable {
    case overview
    case timeline
    case files
    case assistant
    case reports(ReportKind)

    var id: String {
        switch self {
        case .overview: "overview"
        case .timeline: "timeline"
        case .files: "files"
        case .assistant: "assistant"
        case .reports(let kind): "report:\(kind.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .timeline: "Timeline"
        case .files: "File Activity"
        case .assistant: "Assistant"
        case .reports(let kind): "\(kind.title) Reports"
        }
    }
}

@MainActor
@Observable
final class DaySpoolModel {
    // MARK: - Settings & Permissions
    var accepted: Bool
    var paused: Bool
    var textEnabled: Bool
    var ocrEnabled: Bool
    private(set) var fileActivitySince: Date?
    var excludedApps: Set<String>
    private(set) var codexEnabled: Bool
    private(set) var codexPath: String
    private(set) var claudePath: String
    private(set) var agyPath: String
    private(set) var reportProviderKind: ReportProviderKind
    var reportBaseURL: String
    var reportModel: String
    var reportAPIKey: String
    var reportLanguage: String
    var reportWorkKeywords: String
    var reportPersonalKeywords: String
    var testingProvider = false
    var providerTestMessage: String?
    var providerTestSuccess: Bool?
    var syncEnabled: Bool
    var syncFolderPath: String
    var syncIncludeTextAndOCR: Bool
    var syncIncludeReports: Bool
    var syncDeviceName: String
    var launchAtLogin = false
    var launchAtLoginRequiresApproval = false
    var launchAtLoginError: String?

    // MARK: - Sync Status
    var syncHasKey = false
    var syncKeyFingerprint: String?
    var syncing = false
    var lastSyncAt: Date?
    var lastSyncSummary: String?
    var syncError: String?
    var syncPeers: [SyncPeerInfo] = []

    // MARK: - Live Status & Diagnostics
    var generating = false
    var generatingPeriodID: String?
    var statusMessage: String?
    var captureError: String?
    var accessibilityGranted = false
    var screenGranted = false
    var liveSession: JournalEvent?

    // MARK: - Navigation & Filtering
    var activeSection: SidebarSection = .overview {
        didSet {
            if activeSection == .files {
                selectedAppFilter = nil
                selectedAppFilterName = nil
                selectedHourFilter = nil
            }
            switch activeSection {
            case .timeline, .files:
                scheduleJournalReload(debounce: false)
            case .overview:
                if summaryDirty { scheduleDayAnalyticsReload(includeAudit: false) }
                if auditDirty { refreshTimeAuditAnalytics(force: true) }
            case .assistant:
                if auditDirty { refreshTimeAuditAnalytics(force: true) }
            case .reports:
                break
            }
        }
    }
    var selectedDate: Date = Calendar.current.startOfDay(for: Date()) {
        didSet {
            let normalized = calendar.startOfDay(for: selectedDate)
            if normalized != selectedDate {
                selectedDate = normalized
                return
            }
            selectedHourFilter = nil
            scheduleDayAnalyticsReload(includeAudit: true)
            if activeSection == .timeline || activeSection == .files {
                scheduleJournalReload(debounce: false)
            } else {
                journalDirty = true
            }
        }
    }
    var showAllDates = false {
        didSet {
            if showAllDates { selectedHourFilter = nil }
            scheduleJournalReload(debounce: false)
        }
    }
    var search = "" {
        didSet { scheduleJournalReload(debounce: true) }
    }
    var timelineMode: TimelineMode = .story {
        didSet { scheduleJournalReload(debounce: false) }
    }
    var timelineKinds: Set<EventKind> = [.activity, .edit, .ocr] {
        didSet { scheduleJournalReload(debounce: false) }
    }
    var selectedAppFilter: String? {
        didSet { scheduleJournalReload(debounce: false) }
    }
    var selectedAppFilterName: String?
    var selectedHourFilter: Int? {
        didSet { scheduleJournalReload(debounce: false) }
    }

    // MARK: - Loaded Data
    var journal: [JournalEvent] = []
    var timelineBlocks: [TimelineBlock] = []
    var isLoadingJournal = false
    var hasMoreEvents = false
    var daySummary: DaySummary = .empty()
    var todaySummary: DaySummary = .empty()
    var isLoadingSummary = false
    var activeDays: [Date] = []
    var databaseStats: DatabaseStats = .empty
    var reportList: [StoredReport] = []

    // MARK: - Time Audit & Assistant
    var timeAuditConfig: TimeAuditConfig = .defaultConfig()
    var selectedDayBreakdown: TimeBreakdown = .empty
    var recent7dBreakdown: TimeBreakdown = .empty
    var recent14dBreakdown: TimeBreakdown = .empty
    var clarifications: [ClarificationItem] = []
    var assistantMessages: [AssistantChatMessage] = []
    var assistantSending = false
    var assistantError: String?
    var lastClarificationToast: String?
    var canUndoClarification = false

    // MARK: - Internal State
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let store: JournalStore?
    @ObservationIgnored private var capture: CaptureCoordinator?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var jobID: UUID?
    @ObservationIgnored private var journalTask: Task<Void, Never>?
    @ObservationIgnored private var summaryTask: Task<Void, Never>?
    @ObservationIgnored private var todayOnlySummaryTask: Task<Void, Never>?
    @ObservationIgnored private var auditTask: Task<Void, Never>?
    @ObservationIgnored private var auditInFlight = false
    @ObservationIgnored private var auditNeedsRerun = false
    @ObservationIgnored private var auditPendingForce = false
    @ObservationIgnored private var auditPendingDebounceMs: UInt64 = 0
    @ObservationIgnored private var lastAuditRefreshAt = Date.distantPast
    @ObservationIgnored private var auditSyncDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var toastDismissTask: Task<Void, Never>?
    @ObservationIgnored private var undoAuditSnapshot: (config: TimeAuditConfig, item: ClarificationItem)?
    @ObservationIgnored private var assistantTask: Task<Void, Never>?
    @ObservationIgnored private var statsTask: Task<Void, Never>?
    @ObservationIgnored private var changeDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var visibilityObservers: [NSObjectProtocol] = []
    @ObservationIgnored private var isMenuBarPopoverOpen = false
    @ObservationIgnored private var journalDirty = false
    @ObservationIgnored private var summaryDirty = false
    @ObservationIgnored private var auditDirty = false
    @ObservationIgnored private var lastLaunchAtLoginCheck = Date.distantPast
    @ObservationIgnored private var calendar = ReportCalendar.local()
    @ObservationIgnored private var nextQueueScan = Date.distantPast
    @ObservationIgnored private var nextCodexAttempt = Date.distantPast
    @ObservationIgnored private var nextSyncAt = Date.distantPast
    @ObservationIgnored private var statusMessageIsTransientDBError = false
    @ObservationIgnored private var syncTask: Task<Void, Never>?
    @ObservationIgnored private var codexSince: Date?
    @ObservationIgnored private var currentLimit = 200
    private let pageSize = 200
    private let testing: Bool
    private let fixtureWindow: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        testing = ProcessInfo.processInfo.environment["XCTestSessionIdentifier"] != nil ||
            ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        fixtureWindow = arguments.firstIndex(of: "--textedit-fixture-window").flatMap {
            arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil
        }.flatMap { $0.isEmpty ? nil : $0 }
        #else
        fixtureWindow = nil
        #endif
        accepted = defaults.bool(forKey: "captureConsentV2")
        paused = defaults.bool(forKey: "paused")
        textEnabled = defaults.object(forKey: "textEnabled") as? Bool ?? true
        ocrEnabled = defaults.bool(forKey: "ocrEnabled")
        fileActivitySince = !testing && fixtureWindow == nil ? FileActivityPreference.load(from: defaults) : nil
        excludedApps = Set(defaults.stringArray(forKey: "excludedApps") ?? [])
        codexEnabled = defaults.bool(forKey: "codexReportsEnabled")
        codexPath = defaults.string(forKey: "codexPath") ?? ""
        claudePath = defaults.string(forKey: "claudePath") ?? ""
        agyPath = defaults.string(forKey: "agyPath") ?? ""
        let initialProvider = defaults.string(forKey: "reportProviderKind").flatMap(ReportProviderKind.init) ?? .codexCLI
        reportProviderKind = initialProvider
        reportBaseURL = defaults.string(forKey: "reportBaseURL:\(initialProvider.rawValue)") ?? initialProvider.defaultBaseURL
        reportModel = defaults.string(forKey: "reportModel:\(initialProvider.rawValue)") ?? initialProvider.defaultModel
        reportAPIKey = testing ? "" : ReportAPIKeyStore.load(for: initialProvider)
        codexSince = defaults.object(forKey: "codexReportsSince") as? Date
        reportLanguage = defaults.string(forKey: "reportLanguage") ?? "Auto"
        reportWorkKeywords = defaults.string(forKey: "reportWorkKeywords") ?? ""
        reportPersonalKeywords = defaults.string(forKey: "reportPersonalKeywords") ?? ""
        syncEnabled = defaults.bool(forKey: "syncEnabled")
        syncFolderPath = defaults.string(forKey: "syncFolderPath") ?? ""
        syncIncludeTextAndOCR = defaults.object(forKey: "syncIncludeTextAndOCR") as? Bool ?? true
        syncIncludeReports = defaults.object(forKey: "syncIncludeReports") as? Bool ?? true
        syncDeviceName = SyncDeviceIdentity.currentDeviceName(defaults: defaults)
        if let zone = defaults.string(forKey: "journalTimeZone").flatMap(TimeZone.init(identifier:)) {
            calendar.timeZone = zone
        }
        selectedDate = calendar.startOfDay(for: Date())

        do {
            if testing {
                store = try JournalStore(path: ":memory:")
            } else if fixtureWindow != nil {
                let folder = FileManager.default.temporaryDirectory
                    .appendingPathComponent("DaySpool-fixture-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                store = try JournalStore(path: folder.appendingPathComponent("journal.sqlite").path)
            } else {
                store = try JournalStore.local()
            }
        } catch {
            store = nil
            captureError = error.localizedDescription
        }

        if let store, !testing {
            capture = CaptureCoordinator(
                store: store,
                fixtureWindow: fixtureWindow,
                onChange: { [weak self] in self?.handleStoreMutation() },
                onLiveSession: { [weak self] session in self?.handleLiveSessionUpdate(session) },
                onError: { [weak self] in self?.captureError = $0 }
            )
            capture?.start()
            applyCaptureSettings()
            if fixtureWindow == nil, ProcessInfo.processInfo.arguments.contains("--enable-codex-reports") {
                if !codexEnabled { codexSince = Date() }
                codexEnabled = true
                persistReportSettings()
            }
            configureDefaultLaunchAtLogin()
            installWindowVisibilityObservers()
            refreshSyncKeyStatus()
            loadTimeAuditAndMessages()
            reloadReports()
            scheduleDayAnalyticsReload(includeAudit: false)
            refreshTimeAuditAnalytics(force: true)
            scheduleJournalReload(debounce: false)
            refreshDatabaseStats()
            if ProcessInfo.processInfo.arguments.contains("--generate-today") {
                generateManualDayReport(for: Date())
            }
            watch = Task { [weak self] in
                while !Task.isCancelled {
                    self?.poll()
                    try? await Task.sleep(for: .seconds(4))
                }
            }
        }
    }

    deinit {
        let center = NotificationCenter.default
        for token in visibilityObservers {
            center.removeObserver(token)
        }
    }

    // MARK: - UI Visibility & Deferred Refresh Gating

    private var isMainWindowVisibleOnScreen: Bool {
        guard let app = NSApp, !app.isHidden else { return false }
        return app.windows.contains { window in
            guard window.isVisible, !window.isMiniaturized else { return false }
            let isMain = window.identifier?.rawValue == "journal"
                || (window.level == .normal && window.styleMask.contains(.titled))
            return isMain && window.occlusionState.contains(.visible)
        }
    }

    func setMenuBarPopoverOpen(_ open: Bool) {
        isMenuBarPopoverOpen = open
        if open && summaryDirty {
            scheduleTodaySummaryOnlyReload()
        }
    }

    func notifyMainWindowVisibilityChanged() {
        flushDeferredUIRefreshesIfVisible()
    }

    private func installWindowVisibilityObservers() {
        guard !testing else { return }
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            NSApplication.didBecomeActiveNotification,
            NSApplication.didUnhideNotification,
            NSWindow.didChangeOcclusionStateNotification,
            NSWindow.didDeminiaturizeNotification,
            NSWindow.didBecomeKeyNotification
        ]
        for name in names {
            visibilityObservers.append(
                center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated {
                        self?.flushDeferredUIRefreshesIfVisible()
                    }
                }
            )
        }
    }

    private func flushDeferredUIRefreshesIfVisible() {
        guard isMainWindowVisibleOnScreen else { return }
        if summaryDirty {
            summaryDirty = false
            scheduleDayAnalyticsReload(includeAudit: false)
        }
        if journalDirty && (activeSection == .timeline || activeSection == .files) {
            journalDirty = false
            scheduleJournalReload(debounce: false, resetLimit: false)
        }
        if auditDirty {
            auditDirty = false
            refreshTimeAuditAnalytics(force: true)
        }
    }

    /// Runs a detached background operation while properly propagating Swift Task cancellation
    /// so superseded refreshes stop immediately instead of piling up across cooperative threads.
    private nonisolated static func runCancellableDetached<T: Sendable>(
        priority: TaskPriority = .utility,
        operation: @escaping @Sendable () throws -> T
    ) async throws -> T {
        let worker = Task.detached(priority: priority, operation: operation)
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    private nonisolated static func runCancellableDetached<T: Sendable>(
        priority: TaskPriority = .utility,
        operation: @escaping @Sendable () -> T
    ) async -> T {
        let worker = Task.detached(priority: priority, operation: operation)
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }

    // MARK: - Computed Properties
    var isRecording: Bool { accepted && !paused && store != nil && !testing }
    var filesEnabled: Bool { fileActivitySince != nil }
    var localCalendar: Calendar { calendar }
    var isViewingToday: Bool { calendar.isDateInToday(selectedDate) }
    var canGoNextDay: Bool { !isViewingToday && selectedDate < calendar.startOfDay(for: Date()) }
    var codexExecutable: URL? { CodexCLI.locate(override: codexPath) }

    var activeQueryKinds: Set<EventKind> {
        switch activeSection {
        case .files: [.file]
        case .timeline: timelineKinds
        default: timelineKinds
        }
    }

    var selectedDayLabel: String {
        if calendar.isDateInToday(selectedDate) { return "Today" }
        if calendar.isDateInYesterday(selectedDate) { return "Yesterday" }
        return selectedDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
    }

    // MARK: - Navigation Helpers
    func goToPreviousDay() {
        showAllDates = false
        if let prev = calendar.date(byAdding: .day, value: -1, to: selectedDate) {
            selectedDate = prev
        }
    }

    func goToNextDay() {
        guard canGoNextDay else { return }
        showAllDates = false
        if let next = calendar.date(byAdding: .day, value: 1, to: selectedDate) {
            let today = calendar.startOfDay(for: Date())
            selectedDate = min(next, today)
        }
    }

    func goToToday() {
        showAllDates = false
        selectedDate = calendar.startOfDay(for: Date())
    }

    func jumpToTimeline(appBundleID: String? = nil, appName: String? = nil, hour: Int? = nil, kinds: Set<EventKind>? = nil) {
        if let kinds {
            timelineKinds = kinds
            timelineMode = .raw
        } else {
            timelineMode = .story
        }
        selectedAppFilter = appBundleID
        selectedAppFilterName = appName
        selectedHourFilter = hour
        showAllDates = false
        activeSection = .timeline
    }

    func toggleTimelineKind(_ kind: EventKind) {
        if timelineKinds.contains(kind) {
            if timelineKinds.count > 1 {
                timelineKinds.remove(kind)
            }
        } else {
            timelineKinds.insert(kind)
        }
    }

    func clearTimelineFilters() {
        search = ""
        selectedAppFilter = nil
        selectedAppFilterName = nil
        selectedHourFilter = nil
        showAllDates = false
        timelineKinds = [.activity, .edit, .ocr]
    }

    func loadMoreEvents() {
        guard hasMoreEvents, !isLoadingJournal else { return }
        currentLimit += pageSize
        scheduleJournalReload(debounce: false, resetLimit: false)
    }

    func dismissCaptureError() { captureError = nil }
    func dismissStatusMessage() {
        statusMessage = nil
        statusMessageIsTransientDBError = false
    }

    // MARK: - Capture & Permissions
    func acceptCapture() {
        guard store != nil else { return }
        accepted = true
        paused = false
        defaults.set(calendar.timeZone.identifier, forKey: "journalTimeZone")
        applyCaptureSettings()
    }

    func togglePause() {
        guard accepted else { return }
        paused.toggle()
        if paused { liveSession = nil }
        applyCaptureSettings()
    }

    func pauseForTermination() {
        capture?.configure(CaptureOptions())
        job?.cancel()
        syncTask?.cancel()
        if syncEnabled, !testing, fixtureWindow == nil, let store,
           !syncFolderPath.isEmpty, let key = SyncKeyStore.loadKey() {
            let config = SyncConfig(
                folderURL: URL(fileURLWithPath: syncFolderPath, isDirectory: true),
                includeTextAndOCR: syncIncludeTextAndOCR,
                includeReports: syncIncludeReports,
                key: key,
                maxChunksPerPass: 2,
                autoReportsEnabled: codexEnabled,
                reportProviderLabel: codexEnabled ? activeProviderLabel : nil
            )
            _ = try? SyncEngine.sync(store: store, config: config)
        }
    }

    func requestAccessibility() {
        AccessibilityReader.requestPermission()
        refreshPermissions()
    }

    func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        refreshPermissions()
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    func openScreenRecordingSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
    }

    func refreshPermissions() {
        refreshPermissions(includeLoginItems: true)
    }

    func refreshPermissions(includeLoginItems: Bool) {
        accessibilityGranted = AXIsProcessTrusted()
        screenGranted = CGPreflightScreenCaptureAccess()
        if includeLoginItems {
            refreshLaunchAtLoginStatus()
            lastLaunchAtLoginCheck = Date()
        }
    }

    // MARK: - Launch at Login

    private func configureDefaultLaunchAtLogin() {
        guard !testing, fixtureWindow == nil else { return }
        if !defaults.bool(forKey: "launchAtLoginConfigured") {
            defaults.set(true, forKey: "launchAtLoginConfigured")
            if SMAppService.mainApp.status != .enabled {
                do {
                    try SMAppService.mainApp.register()
                } catch {
                    launchAtLoginError = error.localizedDescription
                }
            }
        }
        refreshLaunchAtLoginStatus()
    }

    func refreshLaunchAtLoginStatus() {
        guard !testing else { return }
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled || status == .requiresApproval)
        launchAtLoginRequiresApproval = (status == .requiresApproval)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        guard !testing else { return }
        defaults.set(true, forKey: "launchAtLoginConfigured")
        launchAtLoginError = nil
        do {
            if enabled {
                if SMAppService.mainApp.status != .enabled {
                    try SMAppService.mainApp.register()
                }
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        refreshLaunchAtLoginStatus()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    func applyCaptureSettings() {
        defaults.set(accepted, forKey: "captureConsentV2")
        defaults.set(paused, forKey: "paused")
        defaults.set(textEnabled, forKey: "textEnabled")
        defaults.set(ocrEnabled, forKey: "ocrEnabled")
        defaults.set(excludedApps.sorted(), forKey: "excludedApps")
        capture?.configure(.init(active: isRecording, textEnabled: textEnabled, ocrEnabled: ocrEnabled,
                                 filesEnabled: filesEnabled, excludedApps: excludedApps,
                                 syncFolderPath: syncFolderPath))
        refreshPermissions()
    }

    func excludeApp(bundleID: String) {
        guard !bundleID.isEmpty, bundleID != "local.files" else { return }
        excludedApps.insert(bundleID)
        applyCaptureSettings()
    }

    func setFileActivityEnabled(_ enabled: Bool) {
        guard enabled != filesEnabled else { return }
        fileActivitySince = enabled ? Date() : nil
        FileActivityPreference.save(fileActivitySince, to: defaults)
        applyCaptureSettings()
        cancelJob()
        retryReports()
    }

    // MARK: - AI Providers & Reports
    var currentProviderConfig: ReportProviderConfig {
        let exePath: String = switch reportProviderKind {
        case .codexCLI: codexPath
        case .claudeCLI: claudePath
        case .agyCLI: agyPath
        default: ""
        }
        return ReportProviderConfig(
            kind: reportProviderKind,
            executablePath: exePath,
            baseURL: reportBaseURL,
            model: reportModel,
            apiKey: reportAPIKey
        )
    }

    var activeCLIExecutable: URL? {
        switch reportProviderKind {
        case .codexCLI: CodexCLI.locate(override: codexPath)
        case .claudeCLI: ClaudeCLI.locate(override: claudePath)
        case .agyCLI: AgyCLI.locate(override: agyPath)
        default: nil
        }
    }

    var hasActiveCLIOverride: Bool {
        switch reportProviderKind {
        case .codexCLI: !codexPath.isEmpty
        case .claudeCLI: !claudePath.isEmpty
        case .agyCLI: !agyPath.isEmpty
        default: false
        }
    }

    var activeProviderLabel: String {
        if let client = try? ReportProviderFactory.makeClient(from: currentProviderConfig) {
            return client.displayName
        }
        return currentProviderConfig.displayLabel
    }

    var isProviderReady: Bool {
        (try? ReportProviderFactory.makeClient(from: currentProviderConfig)) != nil
    }

    func switchReportProvider(_ kind: ReportProviderKind) {
        guard kind != reportProviderKind else { return }
        persistReportSettings()
        reportProviderKind = kind
        reportBaseURL = defaults.string(forKey: "reportBaseURL:\(kind.rawValue)") ?? kind.defaultBaseURL
        reportModel = defaults.string(forKey: "reportModel:\(kind.rawValue)") ?? kind.defaultModel
        reportAPIKey = testing ? "" : ReportAPIKeyStore.load(for: kind)
        providerTestMessage = nil
        providerTestSuccess = nil
        statusMessage = nil
        defaults.set(kind.rawValue, forKey: "reportProviderKind")
        cancelJob()
        if codexEnabled { retryReports() }
    }

    func applyOpenAIPreset(_ preset: OpenAIPreset) {
        if reportProviderKind != .openAICompatible {
            switchReportProvider(.openAICompatible)
        }
        reportBaseURL = preset.baseURL
        reportModel = preset.model
        saveReportSettings()
    }

    /// Sets which Mac is the sole automatic scheduled summary host across synced Macs (`nil` = Off).
    /// Automatically syncs to peers so the previous host stands down and the chosen host takes over.
    func setSummaryHost(deviceID: String?) {
        let becomingLocalHost = (deviceID == localDeviceID)
        let wasLocalHost = codexEnabled

        if becomingLocalHost && !wasLocalHost {
            // Avoid truncating an already-started day/week when taking over host duties in a synced workspace.
            codexSince = isMultiDeviceSyncActive ? nil : calendar.startOfDay(for: Date())
        }
        codexEnabled = becomingLocalHost
        persistReportSettings()
        if !becomingLocalHost {
            cancelJob()
        }

        var updated = timeAuditConfig
        updated.summaryHostDeviceID = deviceID
        updated.summaryHostUpdatedAt = Date()
        updated.updatedAt = Date()
        persistTimeAuditConfig(updated, debounceAnalytics: false)

        if becomingLocalHost {
            retryReports()
        } else if syncEnabled {
            syncNow(forceExport: true)
        }
    }

    func setCodexEnabled(_ enabled: Bool) {
        setSummaryHost(deviceID: enabled ? localDeviceID : nil)
    }

    func setReportLanguage(_ language: String) {
        guard reportLanguage != language else { return }
        reportLanguage = language
        defaults.set(language, forKey: "reportLanguage")
        var updated = timeAuditConfig
        updated.reportLanguage = language
        updated.reportLanguageUpdatedAt = Date()
        updated.updatedAt = Date()
        persistTimeAuditConfig(updated, debounceAnalytics: false)
    }

    var isMultiDeviceSyncActive: Bool {
        syncEnabled && syncIncludeReports && syncPeers.filter(\.keyMatches).count > 1
    }

    /// The synced device ID selected as the automatic summary host (`nil` = Off).
    var summaryHostDeviceID: String? {
        if timeAuditConfig.summaryHostUpdatedAt != nil {
            return timeAuditConfig.summaryHostDeviceID
        }
        if codexEnabled { return localDeviceID }
        return activeRemoteAutoReportPeer?.deviceID
    }

    /// Returns another synced Mac that currently handles scheduled automatic AI reports.
    var remoteSummaryHostPeer: SyncPeerInfo? {
        guard syncEnabled, syncIncludeReports else { return nil }
        if timeAuditConfig.summaryHostUpdatedAt != nil {
            guard let hostID = timeAuditConfig.summaryHostDeviceID, hostID != localDeviceID else { return nil }
            return syncPeers.first { $0.deviceID == hostID && $0.keyMatches }
        }
        return activeRemoteAutoReportPeer
    }

    /// Returns another synced Mac that currently advertises automatic AI reports enabled
    /// with a matching encryption key (active within the last 14 days).
    var activeRemoteAutoReportPeer: SyncPeerInfo? {
        guard syncEnabled, syncIncludeReports else { return nil }
        let staleCutoff = Date().addingTimeInterval(-14 * 86_400)
        return syncPeers.first {
            !$0.isCurrentDevice && $0.keyMatches && $0.autoReportsEnabled && $0.updatedAt >= staleCutoff
        }
    }

    /// Reconciles local `codexEnabled` and `reportLanguage` with authoritative synced workspace settings.
    private func applySyncedWorkspaceSettings(from config: TimeAuditConfig) {
        if config.summaryHostUpdatedAt != nil {
            let shouldBeHost = (config.summaryHostDeviceID == localDeviceID)
            if shouldBeHost != codexEnabled {
                if shouldBeHost {
                    codexSince = nil
                } else {
                    cancelJob()
                }
                codexEnabled = shouldBeHost
                persistReportSettings()
                if shouldBeHost {
                    nextQueueScan = .distantPast
                    nextCodexAttempt = .distantPast
                }
            }
        }
        if let syncedLang = config.reportLanguage, !syncedLang.isEmpty, syncedLang != reportLanguage {
            reportLanguage = syncedLang
            defaults.set(syncedLang, forKey: "reportLanguage")
        }
    }

    func selectCodex(at path: String) {
        guard codexPath != path else { return }
        codexPath = path
        if reportProviderKind == .codexCLI { codexEnabled = false }
        saveReportSettings()
    }

    func selectCLIExecutable(at path: String) {
        switch reportProviderKind {
        case .codexCLI:
            guard codexPath != path else { return }
            codexPath = path
        case .claudeCLI:
            guard claudePath != path else { return }
            claudePath = path
        case .agyCLI:
            guard agyPath != path else { return }
            agyPath = path
        default:
            return
        }
        providerTestMessage = nil
        providerTestSuccess = nil
        saveReportSettings()
    }

    var projectCategoryRules: ProjectCategoryRules {
        ProjectCategoryRules(
            workKeywords: ProjectCategoryRules.parse(reportWorkKeywords),
            personalKeywords: ProjectCategoryRules.parse(reportPersonalKeywords)
        )
    }

    func saveProjectCategoryRules() {
        defaults.set(reportWorkKeywords, forKey: "reportWorkKeywords")
        defaults.set(reportPersonalKeywords, forKey: "reportPersonalKeywords")
        refreshTimeAuditAnalytics()
    }

    // MARK: - Time Audit Rules, Clarifications & AI Assistant

    private func loadTimeAuditAndMessages() {
        guard let store else { return }
        do {
            var loaded = try store.loadTimeAuditConfig()
            var changed = false
            let legacy = projectCategoryRules
            if loaded.rules.isEmpty && !legacy.isEmpty {
                loaded.seedFromLegacyKeywordsIfEmpty(legacy)
                changed = true
            }
            // Seed synced summary host from the currently active host Mac once so peers stay in lockstep.
            if loaded.summaryHostUpdatedAt == nil && codexEnabled {
                loaded.summaryHostDeviceID = localDeviceID
                loaded.summaryHostUpdatedAt = Date(timeIntervalSince1970: 1_700_000_001)
                changed = true
            }
            if loaded.reportLanguageUpdatedAt == nil && reportLanguage != "Auto" {
                loaded.reportLanguage = reportLanguage
                loaded.reportLanguageUpdatedAt = Date(timeIntervalSince1970: 1_700_000_001)
                changed = true
            }
            if changed {
                try? store.saveTimeAuditConfig(loaded)
            }
            timeAuditConfig = loaded
            applySyncedWorkspaceSettings(from: loaded)
            assistantMessages = (try? store.loadAssistantMessages()) ?? []
        } catch {
            timeAuditConfig = .defaultConfig()
        }
    }

    private func persistTimeAuditConfig(_ updated: TimeAuditConfig, debounceAnalytics: Bool = false) {
        timeAuditConfig = updated
        guard let store else { return }
        let snapshot = updated
        Task.detached(priority: .utility) {
            try? store.saveTimeAuditConfig(snapshot)
        }
        refreshTimeAuditAnalytics(debounceMs: debounceAnalytics ? 320 : 0)
        if syncEnabled {
            auditSyncDebounceTask?.cancel()
            auditSyncDebounceTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(debounceAnalytics ? 1500 : 250))
                guard !Task.isCancelled, let self, self.syncEnabled else { return }
                self.syncNow(forceExport: true)
            }
        }
    }

    func refreshTimeAuditAnalytics(debounceMs: UInt64 = 0, force: Bool = true) {
        guard let store, !testing else { return }
        if !force {
            let elapsed = Date().timeIntervalSince(lastAuditRefreshAt)
            if elapsed < 30 {
                auditDirty = true
                return
            }
        }

        // Single-flight coalescing: never allow more than one background Time Audit pass
        // to execute simultaneously. If a pass is already running, cancel it and coalesce
        // all incoming requests into a single follow-up run once it unwinds.
        if auditInFlight {
            auditNeedsRerun = true
            auditPendingForce = auditPendingForce || force
            auditPendingDebounceMs = debounceMs
            auditTask?.cancel()
            return
        }

        let config = timeAuditConfig
        let legacy = projectCategoryRules
        let cal = calendar
        let selDate = selectedDate
        let now = Date()
        let priority: TaskPriority = force ? .userInitiated : .utility

        auditDirty = false
        auditInFlight = true
        auditTask?.cancel()
        auditTask = Task { [weak self] in
            defer {
                if let self {
                    self.auditInFlight = false
                    if self.auditNeedsRerun {
                        let nextForce = self.auditPendingForce
                        let nextDebounce = self.auditPendingDebounceMs
                        self.auditNeedsRerun = false
                        self.auditPendingForce = false
                        self.auditPendingDebounceMs = 0
                        self.refreshTimeAuditAnalytics(debounceMs: nextDebounce, force: nextForce)
                    }
                }
            }
            if debounceMs > 0 {
                try? await Task.sleep(for: .milliseconds(debounceMs))
                guard !Task.isCancelled else { return }
            }
            let computed = await Self.runCancellableDetached(priority: priority) { () -> TimeAuditSnapshot? in
                guard !Task.isCancelled else { return nil }
                let dayInterval = cal.dateInterval(of: .day, for: selDate) ?? DateInterval(start: selDate, duration: 86_400)
                let interval14d = DateInterval(start: now.addingTimeInterval(-14 * 86_400), end: now)
                let interval7d = DateInterval(start: now.addingTimeInterval(-7 * 86_400), end: now)

                let samples14d = (try? store.activitySamples(in: interval14d)) ?? []
                guard !Task.isCancelled else { return nil }

                let dayInside14d = dayInterval.start >= interval14d.start && dayInterval.end <= interval14d.end
                let externalDaySamples: [ActivitySample]?
                if dayInside14d {
                    externalDaySamples = nil
                } else {
                    externalDaySamples = (try? store.activitySamples(in: dayInterval)) ?? []
                }
                guard !Task.isCancelled else { return nil }

                return TimeAuditAnalyzer.analyze(
                    samples14d: samples14d,
                    externalDaySamples: externalDaySamples,
                    dayInterval: dayInterval,
                    interval7d: interval7d,
                    interval14d: interval14d,
                    config: config,
                    legacyRules: legacy
                )
            }
            guard !Task.isCancelled, let computed, let self else { return }
            self.lastAuditRefreshAt = Date()
            self.selectedDayBreakdown = computed.selectedDay
            self.recent7dBreakdown = computed.recent7d
            self.recent14dBreakdown = computed.recent14d
            self.clarifications = computed.clarifications
        }
    }

    func resolveClarification(_ item: ClarificationItem, withTag tag: ActivityTag) {
        let previousConfig = timeAuditConfig
        var config = timeAuditConfig
        switch item.kind {
        case .unclassifiedProject, .aiQuestion:
            guard !item.suggestedPattern.isEmpty else { return }
            config.upsertRule(ClassificationRule(
                tagID: tag.id,
                matchType: item.suggestedMatchType,
                pattern: item.suggestedPattern,
                bundleFilter: item.suggestedBundleFilter,
                note: "Confirmed from Clarification Inbox"
            ))
        case .blackBoxSession:
            guard let start = item.blockStart, let end = item.blockEnd else { return }
            config.addOverride(TimeBlockOverride(
                start: start,
                end: end,
                bundleID: item.bundleID,
                tagID: tag.id,
                note: "Tagged \(item.appName) block"
            ))
        }
        // Optimistic immediate removal so UI animates smoothly in 0ms instead of stalling on SQLite scan.
        undoAuditSnapshot = (previousConfig, item)
        canUndoClarification = true
        clarifications.removeAll { $0.id == item.id }
        showClarificationToast("\(item.title) → \(tag.name)")
        persistTimeAuditConfig(config, debounceAnalytics: true)
    }

    func dismissClarification(_ item: ClarificationItem) {
        let previousConfig = timeAuditConfig
        var config = timeAuditConfig
        config.dismissClarification(key: item.id)
        undoAuditSnapshot = (previousConfig, item)
        canUndoClarification = true
        clarifications.removeAll { $0.id == item.id }
        showClarificationToast("Skipped \(item.title)")
        persistTimeAuditConfig(config, debounceAnalytics: true)
    }

    func undoLastClarification() {
        guard let snap = undoAuditSnapshot else { return }
        undoAuditSnapshot = nil
        canUndoClarification = false
        lastClarificationToast = nil
        toastDismissTask?.cancel()
        if !clarifications.contains(where: { $0.id == snap.item.id }) {
            clarifications.insert(snap.item, at: 0)
        }
        persistTimeAuditConfig(snap.config, debounceAnalytics: false)
    }

    private func showClarificationToast(_ message: String) {
        lastClarificationToast = message
        toastDismissTask?.cancel()
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, let self else { return }
            self.lastClarificationToast = nil
            self.canUndoClarification = false
        }
    }

    func quickAddRule(pattern: String, tag: ActivityTag, matchType: ClassificationRule.MatchType = .windowContains) {
        var config = timeAuditConfig
        config.upsertRule(ClassificationRule(tagID: tag.id, matchType: matchType, pattern: pattern))
        persistTimeAuditConfig(config)
    }

    func deleteAuditRule(id: String) {
        var config = timeAuditConfig
        config.deleteRule(id: id)
        persistTimeAuditConfig(config)
    }

    func upsertAuditTag(_ tag: ActivityTag) {
        var config = timeAuditConfig
        config.upsertTag(tag)
        persistTimeAuditConfig(config)
    }

    func deleteAuditTag(id: String) {
        var config = timeAuditConfig
        config.deleteTag(id: id)
        persistTimeAuditConfig(config)
    }

    func addAuditMemory(_ text: String) {
        var config = timeAuditConfig
        config.addMemory(text)
        persistTimeAuditConfig(config)
    }

    func deleteAuditMemory(id: String) {
        var config = timeAuditConfig
        config.deleteMemory(id: id)
        persistTimeAuditConfig(config)
    }

    func deleteAuditOverride(id: String) {
        var config = timeAuditConfig
        config.deleteOverride(id: id)
        persistTimeAuditConfig(config)
    }

    func askAssistantProactiveScan() {
        let langIsZh = reportLanguage.contains("Chinese") ||
            (reportLanguage == "Auto" && Locale.preferredLanguages.first?.hasPrefix("zh") == true)
        let prompt = langIsZh
            ? "请主动扫描我最近 14 天未归类的高频项目、黑盒时段和近期日报中边界不清晰的事项，挑选 3–5 个最有价值的问题来问我，并附上你建议的标签或规则。"
            : "Proactively scan my last 14 days of unclassified high-duration projects, black-box sessions, and ambiguous report items. Ask me 3–5 concise clarifying questions with suggested tags or rules."
        sendAssistantMessage(prompt)
    }

    func clearAssistantChat() {
        assistantTask?.cancel()
        assistantSending = false
        assistantError = nil
        assistantMessages = []
        try? store?.clearAssistantMessages()
    }

    func sendAssistantMessage(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !assistantSending, let store else { return }
        let client: any ReportSummarizingClient
        do {
            client = try ReportProviderFactory.makeClient(from: currentProviderConfig)
        } catch {
            assistantError = error.localizedDescription
            return
        }

        let userMsg = AssistantChatMessage(role: .user, text: trimmed)
        assistantMessages.append(userMsg)
        try? store.appendAssistantMessage(userMsg)
        assistantError = nil
        assistantSending = true

        let historySnapshot = assistantMessages
        let configSnapshot = timeAuditConfig
        let legacySnapshot = projectCategoryRules
        let b14 = recent14dBreakdown
        let b7 = recent7dBreakdown
        let pendingClarifications = clarifications
        let recentReports = Array(reportList.filter { $0.state == .ready }.prefix(8))
        let lang = reportLanguage == "Auto"
            ? (Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "Simplified Chinese" : "English")
            : reportLanguage

        assistantTask = Task { [weak self] in
            defer { self?.assistantSending = false }
            do {
                let reply = try await AssistantService.send(
                    userMessage: trimmed,
                    history: historySnapshot,
                    config: configSnapshot,
                    legacyRules: legacySnapshot,
                    breakdown14d: b14,
                    breakdown7d: b7,
                    clarifications: pendingClarifications,
                    recentReports: recentReports,
                    language: lang,
                    client: client
                )
                guard !Task.isCancelled, let self else { return }
                var summaries: [String] = []
                if !reply.actions.isEmpty {
                    var updated = self.timeAuditConfig
                    summaries = AssistantService.applyActions(reply.actions, to: &updated)
                    if !summaries.isEmpty {
                        self.persistTimeAuditConfig(updated)
                    }
                }
                let assistantMsg = AssistantChatMessage(
                    role: .assistant,
                    text: reply.reply,
                    appliedSummaries: summaries,
                    followUps: reply.followUpQuestions
                )
                self.assistantMessages.append(assistantMsg)
                try? store.appendAssistantMessage(assistantMsg)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.assistantError = error.localizedDescription
            }
        }
    }

    func saveReportSettings() {
        persistReportSettings()
        cancelJob()
        if codexEnabled { retryReports() }
    }

    private func persistReportSettings() {
        defaults.set(codexEnabled, forKey: "codexReportsEnabled")
        defaults.set(codexPath, forKey: "codexPath")
        defaults.set(claudePath, forKey: "claudePath")
        defaults.set(agyPath, forKey: "agyPath")
        defaults.set(reportProviderKind.rawValue, forKey: "reportProviderKind")
        defaults.set(reportBaseURL, forKey: "reportBaseURL:\(reportProviderKind.rawValue)")
        defaults.set(reportModel, forKey: "reportModel:\(reportProviderKind.rawValue)")
        if !testing && !reportProviderKind.isCLI {
            ReportAPIKeyStore.save(reportAPIKey, for: reportProviderKind)
        }
        defaults.set(reportLanguage, forKey: "reportLanguage")
        defaults.set(reportWorkKeywords, forKey: "reportWorkKeywords")
        defaults.set(reportPersonalKeywords, forKey: "reportPersonalKeywords")
        defaults.set(codexSince, forKey: "codexReportsSince")
    }

    func testReportProvider() {
        guard !testingProvider else { return }
        persistReportSettings()
        let client: any ReportSummarizingClient
        do {
            client = try ReportProviderFactory.makeClient(from: currentProviderConfig)
        } catch {
            providerTestSuccess = false
            providerTestMessage = error.localizedDescription
            return
        }
        testingProvider = true
        providerTestMessage = nil
        providerTestSuccess = nil
        Task { [weak self] in
            defer { self?.testingProvider = false }
            let probe = ReportInput(detail: "10:00 · activity · DaySpool / Connection Test · 60s", evidenceIDs: ["probe-1"])
            do {
                _ = try await client.summarize(kind: .day, input: [probe], language: "English", timeContext: "Total active time: 1m")
                self?.providerTestSuccess = true
                self?.providerTestMessage = "\(client.displayName) connected and returned valid structured JSON."
            } catch {
                self?.providerTestSuccess = false
                self?.providerTestMessage = error.localizedDescription
            }
        }
    }

    func generateLastHour() {
        guard job == nil, !testing, fixtureWindow == nil, let store else { return }
        let client: any ReportSummarizingClient
        do {
            client = try ReportProviderFactory.makeClient(from: currentProviderConfig)
        } catch {
            statusMessage = error.localizedDescription
            return
        }
        let end = Date(timeIntervalSince1970: Date().timeIntervalSince1970.rounded(.down))
        let period = ReportPeriod(kind: .hour, start: end.addingTimeInterval(-3600), end: end, isManual: true)
        do {
            try store.enqueue(period)
            reloadReports()
            run(.init(period: period, state: .pending, content: nil, nextAttempt: .distantPast),
                store: store, client: client)
        } catch { statusMessage = error.localizedDescription }
    }

    func generateManualDayReport(for date: Date? = nil) {
        guard job == nil, !testing, fixtureWindow == nil, let store else { return }
        let client: any ReportSummarizingClient
        do {
            client = try ReportProviderFactory.makeClient(from: currentProviderConfig)
        } catch {
            statusMessage = error.localizedDescription
            return
        }
        let targetDate = date ?? selectedDate
        guard let interval = calendar.dateInterval(of: .day, for: targetDate) else { return }
        let now = Date()
        let end = min(interval.end, Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)))
        guard end > interval.start else { return }
        let period = ReportPeriod(kind: .day, start: interval.start, end: end, isManual: true)
        do {
            try store.enqueue(period)
            reloadReports()
            run(.init(period: period, state: .pending, content: nil, nextAttempt: .distantPast),
                store: store, client: client)
        } catch { statusMessage = error.localizedDescription }
    }

    func generateManualWeekReport(for date: Date? = nil) {
        guard job == nil, !testing, fixtureWindow == nil, let store else { return }
        let client: any ReportSummarizingClient
        do {
            client = try ReportProviderFactory.makeClient(from: currentProviderConfig)
        } catch {
            statusMessage = error.localizedDescription
            return
        }
        let targetDate = date ?? selectedDate
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: targetDate) else { return }
        let now = Date()
        let end = min(interval.end, Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down)))
        guard end > interval.start else { return }
        let period = ReportPeriod(kind: .week, start: interval.start, end: end, isManual: true)
        do {
            try store.enqueue(period)
            reloadReports()
            run(.init(period: period, state: .pending, content: nil, nextAttempt: .distantPast),
                store: store, client: client)
        } catch { statusMessage = error.localizedDescription }
    }

    func regenerateReport(_ report: StoredReport) {
        guard job == nil, !testing, fixtureWindow == nil, let store else { return }
        let client: any ReportSummarizingClient
        do {
            client = try ReportProviderFactory.makeClient(from: currentProviderConfig)
        } catch {
            statusMessage = error.localizedDescription
            return
        }
        do {
            try store.resetReport(report.period)
            reloadReports()
            run(.init(period: report.period, state: .pending, content: nil, nextAttempt: .distantPast),
                store: store, client: client)
        } catch { statusMessage = error.localizedDescription }
    }

    func deleteReport(_ report: StoredReport) {
        if generatingPeriodID == report.period.id { cancelJob() }
        do {
            try store?.deleteReport(report.period)
            reloadReports()
            refreshDatabaseStats()
        } catch { statusMessage = error.localizedDescription }
    }

    func retryReports() {
        do { try store?.retryFailed() }
        catch { statusMessage = error.localizedDescription; return }
        statusMessage = nil
        nextQueueScan = .distantPast
        nextCodexAttempt = .distantPast
        poll()
    }

    // MARK: - Deletion & Inspection
    func delete(_ event: JournalEvent) {
        cancelJob()
        capture?.invalidateSession(ifMatching: event.id)
        if liveSession?.id == event.id { liveSession = nil }
        do {
            try store?.remove(event)
            journal.removeAll { $0.id == event.id || $0.sessionID == event.id }
            reloadReports()
            scheduleJournalReload(debounce: false, resetLimit: false)
            scheduleDayAnalyticsReload()
            refreshDatabaseStats()
        } catch { captureError = error.localizedDescription }
    }

    func deleteBlock(_ block: ActivityBlock) {
        cancelJob()
        for session in block.sessions {
            capture?.invalidateSession(ifMatching: session.id)
            if liveSession?.id == session.id { liveSession = nil }
        }
        do {
            // Removing sessions cascades child edits/OCRs; also remove any orphan items.
            for session in block.sessions {
                try store?.remove(session)
            }
            let sessionIDs = Set(block.sessions.map(\.id))
            for item in block.edits + block.ocrs where item.sessionID == nil || !sessionIDs.contains(item.sessionID!) {
                try store?.remove(item)
            }
            reloadReports()
            scheduleJournalReload(debounce: false, resetLimit: false)
            scheduleDayAnalyticsReload()
            refreshDatabaseStats()
        } catch { captureError = error.localizedDescription }
    }

    func clearJournal() {
        cancelJob()
        paused = true
        liveSession = nil
        applyCaptureSettings()
        do {
            try store?.removeAll()
            nextQueueScan = .distantPast
            journal = []
            daySummary = .empty(for: selectedDate)
            todaySummary = .empty()
            activeDays = []
            reloadReports()
            refreshDatabaseStats()
        } catch { captureError = error.localizedDescription }
    }

    func evidence(_ ids: [String]) -> [JournalEvent] {
        ids.compactMap { try? store?.event(id: $0) }
    }

    func loadChildEvents(forSessionID sessionID: String) async -> [JournalEvent] {
        guard let store else { return [] }
        return await Task.detached(priority: .userInitiated) {
            (try? store.childEvents(forSessionID: sessionID)) ?? []
        }.value
    }

    func refreshDatabaseStats() {
        guard let store else { return }
        statsTask?.cancel()
        statsTask = Task { [weak self] in
            let stats = await Self.runCancellableDetached(priority: .utility) {
                guard !Task.isCancelled else { return DatabaseStats.empty }
                return (try? store.databaseStats()) ?? .empty
            }
            guard !Task.isCancelled else { return }
            self?.databaseStats = stats
        }
    }

    func revealDataFolder() {
        if let dir = JournalStore.dataDirectoryURL {
            NSWorkspace.shared.activateFileViewerSelecting([dir])
        }
    }

    // MARK: - Encrypted Folder Sync

    var localDeviceID: String {
        store?.localDeviceID ?? SyncDeviceIdentity.currentDeviceID(defaults: defaults)
    }

    func refreshSyncKeyStatus() {
        guard !testing else { return }
        if let key = SyncKeyStore.loadKey() {
            syncHasKey = true
            syncKeyFingerprint = SyncCrypto.fingerprint(for: key)
        } else {
            syncHasKey = false
            syncKeyFingerprint = nil
        }
        refreshSyncPeers()
    }

    func refreshSyncPeers() {
        guard !testing, !syncFolderPath.isEmpty else {
            syncPeers = []
            return
        }
        let url = URL(fileURLWithPath: syncFolderPath, isDirectory: true)
        let key = SyncKeyStore.loadKey()
        syncPeers = SyncEngine.discoverPeers(in: url, localDeviceID: localDeviceID, key: key)
    }

    func generateSyncKey() {
        guard !testing else { return }
        do {
            let key = SyncCrypto.generateKey()
            try SyncKeyStore.saveKey(key)
            syncError = nil
            refreshSyncKeyStatus()
        } catch {
            syncError = error.localizedDescription
        }
    }

    @discardableResult
    func importSyncKey(_ encoded: String) -> Bool {
        guard !testing else { return false }
        do {
            let key = try SyncCrypto.decodeKey(encoded)
            try SyncKeyStore.saveKey(key)
            syncError = nil
            refreshSyncKeyStatus()
            if syncEnabled { syncNow() }
            return true
        } catch {
            syncError = error.localizedDescription
            return false
        }
    }

    @discardableResult
    func copySyncKeyToPasteboard() -> Bool {
        guard !testing, let key = SyncKeyStore.loadKey() else { return false }
        let encoded = SyncCrypto.encodeKey(key)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(encoded, forType: .string)
        return true
    }

    func setSyncFolder(_ path: String) {
        syncFolderPath = path
        defaults.set(path, forKey: "syncFolderPath")
        if path.isEmpty {
            syncEnabled = false
            defaults.set(false, forKey: "syncEnabled")
        }
        syncError = nil
        applyCaptureSettings()
        refreshSyncPeers()
        if syncEnabled { syncNow() }
    }

    func setSyncEnabled(_ enabled: Bool) {
        if enabled {
            if syncFolderPath.isEmpty {
                syncError = "Choose a synced folder before enabling sync."
                syncEnabled = false
                defaults.set(false, forKey: "syncEnabled")
                return
            }
            if !syncHasKey {
                syncError = SyncError.missingKey.localizedDescription
                syncEnabled = false
                defaults.set(false, forKey: "syncEnabled")
                return
            }
        }
        syncEnabled = enabled
        defaults.set(enabled, forKey: "syncEnabled")
        syncError = nil
        if enabled { syncNow() }
    }

    func saveSyncScopeSettings() {
        defaults.set(syncIncludeTextAndOCR, forKey: "syncIncludeTextAndOCR")
        defaults.set(syncIncludeReports, forKey: "syncIncludeReports")
        SyncDeviceIdentity.setDeviceName(syncDeviceName, defaults: defaults)
        if syncEnabled { syncNow() }
    }

    func revealSyncFolder() {
        guard !syncFolderPath.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: syncFolderPath)])
    }

    func syncNow(forceExport: Bool = true) {
        guard !testing, fixtureWindow == nil, let store, !syncing else { return }
        guard !syncFolderPath.isEmpty else {
            syncError = "Choose a synced folder first."
            return
        }
        guard let key = SyncKeyStore.loadKey() else {
            syncHasKey = false
            syncKeyFingerprint = nil
            syncError = SyncError.missingKey.localizedDescription
            return
        }

        let config = SyncConfig(
            folderURL: URL(fileURLWithPath: syncFolderPath, isDirectory: true),
            includeTextAndOCR: syncIncludeTextAndOCR,
            includeReports: syncIncludeReports,
            key: key,
            exportMinInterval: forceExport ? 0 : 300,
            autoReportsEnabled: codexEnabled,
            reportProviderLabel: codexEnabled ? activeProviderLabel : nil
        )
        syncing = true
        syncError = nil
        nextSyncAt = Date().addingTimeInterval(60)
        syncTask = Task { [weak self] in
            defer { self?.syncing = false }
            do {
                let result = try await Task.detached(priority: .utility) {
                    try SyncEngine.sync(store: store, config: config)
                }.value
                guard !Task.isCancelled, let self else { return }
                self.lastSyncAt = result.syncedAt
                self.syncPeers = result.peers
                var parts: [String] = []
                let exportedTotal = result.exportedEvents + result.exportedDeletions + result.exportedReports
                let importedTotal = result.importedEvents + result.importedDeletions + result.importedReports
                if exportedTotal > 0 { parts.append("Sent \(exportedTotal)") }
                if importedTotal > 0 { parts.append("Received \(importedTotal)") }
                if result.downloadingICloudChunks > 0 { parts.append("Downloading \(result.downloadingICloudChunks) from iCloud") }
                if result.compactedChunks > 0 { parts.append("Compacted \(result.compactedChunks)") }
                if parts.isEmpty { parts.append("Up to date") }
                if result.peers.count > 1 { parts.append("\(result.peers.count) devices") }
                self.lastSyncSummary = parts.joined(separator: " · ")
                if result.skippedMismatchedChunks > 0 {
                    self.syncError = "Skipped \(result.skippedMismatchedChunks) chunk(s) encrypted with a different Sync Key."
                }
                if result.hadLocalChanges {
                    if result.importedAuditConfig, let reloaded = try? store.loadTimeAuditConfig() {
                        self.timeAuditConfig = reloaded
                        self.applySyncedWorkspaceSettings(from: reloaded)
                    }
                    self.reloadReports()
                    if self.isMainWindowVisibleOnScreen {
                        if self.activeSection == .timeline || self.activeSection == .files {
                            self.scheduleJournalReload(debounce: false, resetLimit: false)
                        } else {
                            self.journalDirty = true
                        }
                        self.scheduleDayAnalyticsReload(includeAudit: true)
                    } else {
                        self.journalDirty = true
                        self.summaryDirty = true
                        self.auditDirty = true
                        if self.isMenuBarPopoverOpen {
                            self.scheduleTodaySummaryOnlyReload()
                        }
                    }
                    self.refreshDatabaseStats()
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.syncError = error.localizedDescription
            }
        }
    }

    // MARK: - Async Data Loading
    private func handleLiveSessionUpdate(_ session: JournalEvent?) {
        liveSession = session
        guard let session else { return }
        if let index = journal.firstIndex(where: { $0.id == session.id }) {
            journal[index].end = session.end
        }
    }

    private func handleStoreMutation() {
        let mainVisible = isMainWindowVisibleOnScreen
        guard mainVisible || isMenuBarPopoverOpen else {
            // Defer all UI SQLite scans & analytics while DaySpool is hidden/occluded in the background.
            journalDirty = true
            summaryDirty = true
            auditDirty = true
            return
        }

        changeDebounceTask?.cancel()
        let delayMs: UInt64 = mainVisible ? 1200 : 800
        changeDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(delayMs))
            guard !Task.isCancelled, let self else { return }
            if self.isMainWindowVisibleOnScreen {
                if (self.isViewingToday || self.showAllDates) &&
                    (self.activeSection == .timeline || self.activeSection == .files) {
                    self.scheduleJournalReload(debounce: false, resetLimit: false)
                } else {
                    self.journalDirty = true
                }
                self.scheduleDayAnalyticsReload(includeAudit: false)
                self.refreshTimeAuditAnalytics(force: false)
            } else if self.isMenuBarPopoverOpen {
                self.journalDirty = true
                self.auditDirty = true
                self.scheduleTodaySummaryOnlyReload()
            } else {
                self.journalDirty = true
                self.summaryDirty = true
                self.auditDirty = true
            }
        }
    }

    private func scheduleTodaySummaryOnlyReload() {
        guard let store else { return }
        let today = calendar.startOfDay(for: Date())
        let cal = calendar
        todayOnlySummaryTask?.cancel()
        todayOnlySummaryTask = Task { [weak self] in
            let todaySum = await Self.runCancellableDetached(priority: .utility) { () -> DaySummary? in
                guard !Task.isCancelled else { return nil }
                return (try? store.daySummary(for: today, calendar: cal)) ?? .empty(for: today)
            }
            guard !Task.isCancelled, let todaySum, let self else { return }
            self.todaySummary = todaySum
            if self.isViewingToday {
                self.daySummary = todaySum
            }
        }
    }

    private func scheduleJournalReload(debounce: Bool, resetLimit: Bool = true) {
        guard let store else { return }
        if resetLimit { currentLimit = pageSize }
        let interval = currentQueryInterval()
        let searchQuery = search
        let section = activeSection
        let mode = timelineMode
        let kinds = activeQueryKinds
        let appFilter = section == .files ? nil : selectedAppFilter
        let hourFilter = selectedHourFilter
        let limit = currentLimit
        let showTrailingIdle = section == .timeline && mode == .story &&
            isViewingToday && !showAllDates && isRecording &&
            searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            appFilter == nil && hourFilter == nil
        let trailingNow: Date? = showTrailingIdle ? Date() : nil

        journalDirty = false
        journalTask?.cancel()
        isLoadingJournal = true
        journalTask = Task { [weak self] in
            if debounce {
                try? await Task.sleep(for: .milliseconds(220))
            }
            guard !Task.isCancelled else { return }
            do {
                if section == .timeline && mode == .story {
                    let blocks = try await Self.runCancellableDetached(priority: .userInitiated) { () throws -> [TimelineBlock] in
                        try Task.checkCancellation()
                        let storyEvents = try store.queryEvents(
                            in: interval,
                            search: "",
                            kinds: [.activity, .edit, .ocr],
                            bundleID: appFilter,
                            limit: interval == nil ? 1500 : 3000,
                            offset: 0
                        )
                        try Task.checkCancellation()
                        let built = TimelineStoryBuilder.build(
                            from: storyEvents,
                            mergeGap: 60,
                            idleThreshold: 180,
                            trailingNow: trailingNow,
                            newestFirst: true
                        )
                        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                        let filtering = !trimmed.isEmpty || appFilter != nil
                        if !filtering { return built }
                        return built.filter { item in
                            switch item {
                            case .idle: return false
                            case .activity(let block): return block.matches(search: trimmed)
                            }
                        }
                    }
                    guard !Task.isCancelled, let self else { return }
                    self.timelineBlocks = blocks
                    self.hasMoreEvents = false
                    self.isLoadingJournal = false
                } else {
                    let fetched = try await Self.runCancellableDetached(priority: .userInitiated) { () throws -> [JournalEvent] in
                        try Task.checkCancellation()
                        return try store.queryEvents(
                            in: interval,
                            search: searchQuery,
                            kinds: kinds,
                            bundleID: appFilter,
                            limit: limit + 1,
                            offset: 0
                        )
                    }
                    guard !Task.isCancelled, let self else { return }
                    self.hasMoreEvents = fetched.count > limit
                    self.journal = Array(fetched.prefix(limit))
                    self.isLoadingJournal = false
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.captureError = error.localizedDescription
                self.isLoadingJournal = false
            }
        }
    }

    private func currentQueryInterval() -> DateInterval? {
        if showAllDates { return nil }
        if let hour = selectedHourFilter,
           let hourStart = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: selectedDate),
           let hourInterval = calendar.dateInterval(of: .hour, for: hourStart) {
            return hourInterval
        }
        return calendar.dateInterval(of: .day, for: selectedDate)
    }

    private func scheduleDayAnalyticsReload(includeAudit: Bool = true) {
        guard let store else { return }
        let date = selectedDate
        let today = calendar.startOfDay(for: Date())
        let cal = calendar
        let viewingToday = cal.isDate(date, inSameDayAs: today)

        summaryDirty = false
        summaryTask?.cancel()
        isLoadingSummary = true
        summaryTask = Task { [weak self] in
            let result = await Self.runCancellableDetached(priority: .utility) { () -> (DaySummary, DaySummary, [Date])? in
                guard !Task.isCancelled else { return nil }
                let selectedSum = (try? store.daySummary(for: date, calendar: cal)) ?? .empty(for: date)
                guard !Task.isCancelled else { return nil }
                let todaySum = viewingToday ? selectedSum : ((try? store.daySummary(for: today, calendar: cal)) ?? .empty(for: today))
                guard !Task.isCancelled else { return nil }
                let days = (try? store.activeDays(calendar: cal, limit: 120)) ?? []
                return (selectedSum, todaySum, days)
            }
            guard !Task.isCancelled, let result, let self else { return }
            self.daySummary = result.0
            self.todaySummary = result.1
            self.activeDays = result.2
            self.isLoadingSummary = false
            if includeAudit {
                self.refreshTimeAuditAnalytics(force: true)
            }
        }
    }

    private func reloadReports() {
        do {
            let cutoff = codexSince ?? .distantPast
            reportList = try store?.reports().filter {
                ReportKind.activeCases.contains($0.period.kind) &&
                    ($0.period.isManual || $0.state == .ready || $0.period.end > cutoff)
            } ?? []
            if statusMessageIsTransientDBError {
                statusMessage = nil
                statusMessageIsTransientDBError = false
            }
        } catch {
            statusMessage = error.localizedDescription
            statusMessageIsTransientDBError = error is JournalStore.DatabaseError
        }
    }

    private func cancelJob() {
        job?.cancel()
        // Keep the active slot occupied until the cancelled request actually returns.
    }

    private func poll() {
        let now = Date()
        let shouldCheckLogin = isMainWindowVisibleOnScreen || now.timeIntervalSince(lastLaunchAtLoginCheck) >= 60
        refreshPermissions(includeLoginItems: shouldCheckLogin)
        guard let store, !testing, fixtureWindow == nil else { return }
        do {
            if syncEnabled, !syncing, now >= nextSyncAt {
                syncNow(forceExport: false)
            }
            if now >= nextQueueScan {
                let inserted = try store.enqueueClosed(now: now.addingTimeInterval(-45), calendar: calendar)
                nextQueueScan = now.addingTimeInterval(20)
                if inserted || statusMessageIsTransientDBError {
                    reloadReports()
                }
                if statusMessageIsTransientDBError {
                    statusMessage = nil
                    statusMessageIsTransientDBError = false
                }
            }
            guard codexEnabled, job == nil, now >= nextCodexAttempt,
                  let next = try store.due(now: now, after: codexSince ?? .distantPast) else { return }
            let client: any ReportSummarizingClient
            do {
                client = try ReportProviderFactory.makeClient(from: currentProviderConfig)
            } catch {
                statusMessage = error.localizedDescription
                statusMessageIsTransientDBError = false
                nextCodexAttempt = now.addingTimeInterval(5 * 60)
                return
            }
            run(next, store: store, client: client)
        } catch {
            statusMessage = error.localizedDescription
            statusMessageIsTransientDBError = error is JournalStore.DatabaseError
            if statusMessageIsTransientDBError {
                nextQueueScan = now.addingTimeInterval(20)
            }
        }
    }

    private func run(_ report: StoredReport, store: JournalStore, client: any ReportSummarizingClient) {
        let cutoff = report.period.isManual ? Date.distantPast : codexSince ?? .distantPast
        let filesSince = fileActivitySince
        let lang = reportLanguage == "Auto"
            ? (Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "Simplified Chinese" : "English")
            : reportLanguage
        let categoryRules = projectCategoryRules
        let auditConfig = timeAuditConfig
        let id = UUID()
        jobID = id
        generating = true
        generatingPeriodID = report.period.id
        job = Task { [weak self] in
            defer {
                if let self, self.jobID == id {
                    self.job = nil
                    self.jobID = nil
                    self.generating = false
                    self.generatingPeriodID = nil
                    self.reloadReports()
                    self.refreshDatabaseStats()
                }
            }
            do {
                let output = try await ReportGenerator(store: store, client: client,
                                                       categoryRules: categoryRules, auditConfig: auditConfig)
                    .generate(period: report.period, language: lang, after: cutoff, filesSince: filesSince)
                try Task.checkCancellation()
                try store.save(output, for: report.period)
                self?.statusMessage = nil
                if let self, self.syncEnabled, self.syncIncludeReports {
                    self.syncNow(forceExport: true)
                }
            } catch {
                guard !Task.isCancelled else { return }
                let now = Date()
                let reportRetry = now.addingTimeInterval(5 * 60)
                try? store.fail(report.period, retry: reportRetry)
                // Back off the failed report by 5 min, but let other queued periods proceed shortly.
                self?.nextCodexAttempt = now.addingTimeInterval(15)
                self?.statusMessage = error.localizedDescription
            }
        }
    }
}
