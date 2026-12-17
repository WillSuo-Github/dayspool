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
    case reports(ReportKind)

    var id: String {
        switch self {
        case .overview: "overview"
        case .timeline: "timeline"
        case .files: "files"
        case .reports(let kind): "report:\(kind.rawValue)"
        }
    }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .timeline: "Timeline"
        case .files: "File Activity"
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
            scheduleJournalReload(debounce: false)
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
            scheduleDayAnalyticsReload()
            scheduleJournalReload(debounce: false)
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

    // MARK: - Internal State
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let store: JournalStore?
    @ObservationIgnored private var capture: CaptureCoordinator?
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var jobID: UUID?
    @ObservationIgnored private var journalTask: Task<Void, Never>?
    @ObservationIgnored private var summaryTask: Task<Void, Never>?
    @ObservationIgnored private var statsTask: Task<Void, Never>?
    @ObservationIgnored private var changeDebounceTask: Task<Void, Never>?
    @ObservationIgnored private var calendar = ReportCalendar.local()
    @ObservationIgnored private var nextQueueScan = Date.distantPast
    @ObservationIgnored private var nextCodexAttempt = Date.distantPast
    @ObservationIgnored private var nextSyncAt = Date.distantPast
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
            refreshSyncKeyStatus()
            reloadReports()
            scheduleDayAnalyticsReload()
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
    func dismissStatusMessage() { statusMessage = nil }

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
                maxChunksPerPass: 2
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
        accessibilityGranted = AXIsProcessTrusted()
        screenGranted = CGPreflightScreenCaptureAccess()
        refreshLaunchAtLoginStatus()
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

    func setCodexEnabled(_ enabled: Bool) {
        if enabled && !codexEnabled { codexSince = Date() }
        codexEnabled = enabled
        saveReportSettings()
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
        guard codexEnabled, job == nil, !testing, fixtureWindow == nil, let store else {
            if !codexEnabled { statusMessage = "Enable AI Reports in Settings to generate reports." }
            return
        }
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
        guard codexEnabled, job == nil, !testing, fixtureWindow == nil, let store else {
            if !codexEnabled { statusMessage = "Enable AI Reports in Settings to generate reports." }
            return
        }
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
        guard codexEnabled, job == nil, !testing, fixtureWindow == nil, let store else {
            if !codexEnabled { statusMessage = "Enable AI Reports in Settings to generate reports." }
            return
        }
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
        guard codexEnabled, job == nil, !testing, fixtureWindow == nil, let store else { return }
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
            let stats = await Task.detached(priority: .utility) {
                (try? store.databaseStats()) ?? .empty
            }.value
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
            exportMinInterval: forceExport ? 0 : 300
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
                    self.reloadReports()
                    self.scheduleJournalReload(debounce: false, resetLimit: false)
                    self.scheduleDayAnalyticsReload()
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
        changeDebounceTask?.cancel()
        changeDebounceTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, let self else { return }
            if self.isViewingToday || self.showAllDates {
                self.scheduleJournalReload(debounce: false, resetLimit: false)
            }
            self.scheduleDayAnalyticsReload()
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

        journalTask?.cancel()
        isLoadingJournal = true
        journalTask = Task { [weak self] in
            if debounce {
                try? await Task.sleep(for: .milliseconds(220))
            }
            guard !Task.isCancelled else { return }
            do {
                if section == .timeline && mode == .story {
                    let storyEvents = try await Task.detached(priority: .userInitiated) {
                        try store.queryEvents(
                            in: interval,
                            search: "",
                            kinds: [.activity, .edit, .ocr],
                            bundleID: appFilter,
                            limit: interval == nil ? 1500 : 3000,
                            offset: 0
                        )
                    }.value
                    let blocks = await Task.detached(priority: .userInitiated) { () -> [TimelineBlock] in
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
                    }.value
                    guard !Task.isCancelled, let self else { return }
                    self.timelineBlocks = blocks
                    self.hasMoreEvents = false
                    self.isLoadingJournal = false
                } else {
                    let fetched = try await Task.detached(priority: .userInitiated) {
                        try store.queryEvents(
                            in: interval,
                            search: searchQuery,
                            kinds: kinds,
                            bundleID: appFilter,
                            limit: limit + 1,
                            offset: 0
                        )
                    }.value
                    guard !Task.isCancelled, let self else { return }
                    self.hasMoreEvents = fetched.count > limit
                    self.journal = Array(fetched.prefix(limit))
                    self.isLoadingJournal = false
                }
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

    private func scheduleDayAnalyticsReload() {
        guard let store else { return }
        let date = selectedDate
        let today = calendar.startOfDay(for: Date())
        let cal = calendar
        let viewingToday = cal.isDate(date, inSameDayAs: today)

        summaryTask?.cancel()
        isLoadingSummary = true
        summaryTask = Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { () -> (DaySummary, DaySummary, [Date]) in
                let selectedSum = (try? store.daySummary(for: date, calendar: cal)) ?? .empty(for: date)
                let todaySum = viewingToday ? selectedSum : ((try? store.daySummary(for: today, calendar: cal)) ?? .empty(for: today))
                let days = (try? store.activeDays(calendar: cal, limit: 120)) ?? []
                return (selectedSum, todaySum, days)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.daySummary = result.0
            self.todaySummary = result.1
            self.activeDays = result.2
            self.isLoadingSummary = false
        }
    }

    private func reloadReports() {
        do {
            let cutoff = codexSince ?? .distantPast
            reportList = try store?.reports().filter {
                ReportKind.activeCases.contains($0.period.kind) &&
                    ($0.period.isManual || $0.state == .ready || $0.period.end > cutoff)
            } ?? []
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    private func cancelJob() {
        job?.cancel()
        // Keep the active slot occupied until the cancelled request actually returns.
    }

    private func poll() {
        refreshPermissions()
        guard let store, !testing, fixtureWindow == nil else { return }
        let now = Date()
        do {
            if syncEnabled, !syncing, now >= nextSyncAt {
                syncNow(forceExport: false)
            }
            if now >= nextQueueScan {
                try store.enqueueClosed(now: now.addingTimeInterval(-45), calendar: calendar)
                nextQueueScan = now.addingTimeInterval(20)
                reloadReports()
            }
            guard codexEnabled, job == nil, now >= nextCodexAttempt,
                  let next = try store.due(now: now, after: codexSince ?? .distantPast) else { return }
            let client: any ReportSummarizingClient
            do {
                client = try ReportProviderFactory.makeClient(from: currentProviderConfig)
            } catch {
                statusMessage = error.localizedDescription
                nextCodexAttempt = now.addingTimeInterval(5 * 60)
                return
            }
            run(next, store: store, client: client)
        } catch { statusMessage = error.localizedDescription }
    }

    private func run(_ report: StoredReport, store: JournalStore, client: any ReportSummarizingClient) {
        let cutoff = report.period.isManual ? Date.distantPast : codexSince ?? .distantPast
        let filesSince = fileActivitySince
        let lang = reportLanguage == "Auto"
            ? (Locale.preferredLanguages.first?.hasPrefix("zh") == true ? "Simplified Chinese" : "English")
            : reportLanguage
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
                let output = try await ReportGenerator(store: store, client: client)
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
