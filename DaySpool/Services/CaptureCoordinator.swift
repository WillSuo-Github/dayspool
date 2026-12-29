import AppKit
import ApplicationServices
import Combine
import CoreGraphics
import Foundation
import OSLog

struct CaptureOptions {
    var active = false
    var textEnabled = true
    var ocrEnabled = false
    var filesEnabled = false
    var excludedApps: Set<String> = []
    var syncFolderPath: String = ""
}

@MainActor
final class CaptureCoordinator {
    private let store: JournalStore
    private let onChange: () -> Void
    private let onLiveSession: (JournalEvent?) -> Void
    private let onError: (String) -> Void
    private let fixtureWindow: String?
    private var options = CaptureOptions()
    private var session: JournalEvent?
    private var sessionPID: pid_t?
    private var suspended = Set<String>()
    private var tokens: Set<AnyCancellable> = []
    private var timer: Timer?
    private var ocrTask: Task<Void, Never>?
    private var ocrToken: UUID?
    private var nextOCR = Date.distantPast
    private var lastOCR = ""
    private var lastFingerprint: Data?
    private struct SuspendedDraft {
        var draft: TextDraftBuffer
        let sessionID: String
        let suspendedAt: Date
    }

    private var field: AXUIElement?
    private var fieldFocus: FocusSnapshot?
    private var activeFieldIsAddressBar = false
    private var fastTextTimer: Timer?
    private var commitKeyMonitor: Any?
    private var lastReturnPressedAt: Date?
    private var suspendedDraft: SuspendedDraft?
    private var lastCommittedEdit: (id: String, sessionID: String, body: String, at: Date)?
    private var emptyWindowTicks = 0
    private var lastBrowserURLCheck = Date.distantPast
    private var cachedBrowserURL: (pid: pid_t, rawTitle: String, url: String?)?
    private var cachedScreenLocked = false
    private var lastFallbackFocusRefresh: TimeInterval = 0
    private var activeSyncExclusion: String = ""
    private lazy var valueObserver = AXValueObserver(
        onValueChanged: { [weak self] in
            self?.sampleActiveFieldImmediately()
        },
        onFocusChanged: { [weak self] in
            self?.handleFocusElementChanged()
        }
    )
    private var textDraft: TextDraftBuffer
    private var lastHeartbeat = Date.distantPast
    private var fixtureStages: [String: String] = [:]
    private var fileGeneration: UUID?
    private lazy var fileMonitor = FileChangeMonitor { [weak self] token, update in
        Task { @MainActor [weak self] in
            self?.handleFiles(update, generation: token)
        }
    }
    private static let fixtureLogger = Logger(subsystem: "com.willsuo.dayspool", category: "CaptureFixture")
    private static let idleSeconds: TimeInterval = 120

    init(store: JournalStore, fixtureWindow: String? = nil,
         onChange: @escaping () -> Void,
         onLiveSession: @escaping (JournalEvent?) -> Void = { _ in },
         onError: @escaping (String) -> Void) {
        self.store = store
        self.fixtureWindow = fixtureWindow
        self.onChange = onChange
        self.onLiveSession = onLiveSession
        self.onError = onError
        self.textDraft = TextDraftBuffer(pauseCommitInterval: fixtureWindow != nil ? 1.2 : 2.0)
    }

    func invalidateSession(ifMatching id: String) {
        guard session?.id == id else { return }
        clearText()
        ocrTask?.cancel(); ocrTask = nil; ocrToken = nil
        lastOCR = ""
        lastFingerprint = nil
        session = nil
        sessionPID = nil
        onLiveSession(nil)
    }

    func configure(_ options: CaptureOptions) {
        endSession()
        self.options = options
        if options.active { tick() }
        else { setFileRecording(false) }
    }

    func start() {
        guard timer == nil else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.publisher(for: NSWorkspace.didActivateApplicationNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }.store(in: &tokens)
        listen(NSWorkspace.willSleepNotification, at: workspace, reason: "sleep", suspend: true)
        listen(NSWorkspace.didWakeNotification, at: workspace, reason: "sleep", suspend: false)
        listen(NSWorkspace.screensDidSleepNotification, at: workspace, reason: "display", suspend: true)
        listen(NSWorkspace.screensDidWakeNotification, at: workspace, reason: "display", suspend: false)
        listen(NSWorkspace.sessionDidResignActiveNotification, at: workspace, reason: "session", suspend: true)
        listen(NSWorkspace.sessionDidBecomeActiveNotification, at: workspace, reason: "session", suspend: false)
        let distributed = DistributedNotificationCenter.default()
        listen(.init("com.apple.screenIsLocked"), at: distributed, reason: "lock", suspend: true)
        listen(.init("com.apple.screenIsUnlocked"), at: distributed, reason: "lock", suspend: false)
        cachedScreenLocked = queryScreenLocked()
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func listen(_ name: Notification.Name, at center: NotificationCenter, reason: String, suspend: Bool) {
        center.publisher(for: name)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if reason == "lock" {
                        self.cachedScreenLocked = suspend
                    }
                    if suspend {
                        self.suspended.insert(reason)
                        self.setFileRecording(false)
                        self.endSession()
                    } else {
                        self.suspended.remove(reason)
                        self.tick()
                    }
                }
            }.store(in: &tokens)
    }

    private func tick() {
        guard options.active, suspended.isEmpty else { setFileRecording(false); return }
        cachedScreenLocked = queryScreenLocked()
        guard !cachedScreenLocked else { setFileRecording(false); endSession(); return }
        setFileRecording(options.filesEnabled && fixtureWindow == nil)
        let now = Date()
        let foreground = fixtureWindow == nil ? NSWorkspace.shared.frontmostApplication :
            NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.TextEdit").first
        if let sessionPID, foreground?.processIdentifier != sessionPID { flushObservedEdit() }
        guard let app = foreground, let id = app.bundleIdentifier,
              id != Bundle.main.bundleIdentifier, !ContentPolicy.excludes(id), !options.excludedApps.contains(id),
              fixtureWindow != nil || inputAge < Self.idleSeconds else {
            endSession()
            return
        }
        let appName = app.localizedName ?? id
        let isBrowser = AccessibilityReader.isBrowser(bundleID: id)
        let shouldQueryBrowserURL = isBrowser && (sessionPID != app.processIdentifier || now.timeIntervalSince(lastBrowserURLCheck) >= 3.0)
        let focus = AXIsProcessTrusted()
            ? AccessibilityReader.focus(pid: app.processIdentifier, bundleID: id, appName: appName, includeBrowserURL: shouldQueryBrowserURL)
            : nil
        if let fixtureWindow, focus?.window?.title != fixtureWindow {
            fixtureStage("window", "waiting for exact accessible fixture window")
            endSession()
            return
        }
        fixtureStage("window", "matched the fixture window")
        let rawTitle = AccessibilityReader.normalizeWindowTitle(
            focus.flatMap { !$0.isProtected ? $0.window?.title : nil } ?? "",
            bundleID: id
        )
        let activeBrowserURL: String?
        if isBrowser, focus?.isProtected != true {
            if shouldQueryBrowserURL {
                lastBrowserURLCheck = now
                cachedBrowserURL = (app.processIdentifier, rawTitle, focus?.browserURL)
                activeBrowserURL = focus?.browserURL
            } else if let cached = cachedBrowserURL, cached.pid == app.processIdentifier, cached.rawTitle == rawTitle {
                activeBrowserURL = cached.url
            } else if AXIsProcessTrusted() {
                // Window title changed within the 3s window: refresh URL without repeating full focus scan.
                let refreshedURL = AccessibilityReader.browserURL(pid: app.processIdentifier, bundleID: id, windowTitle: rawTitle)
                lastBrowserURLCheck = now
                cachedBrowserURL = (app.processIdentifier, rawTitle, refreshedURL)
                activeBrowserURL = refreshedURL
            } else {
                activeBrowserURL = nil
            }
        } else {
            activeBrowserURL = nil
        }

        // Preserve browser URL even when page title is very long (> 200 chars).
        var window = AccessibilityReader.enrichedWindowTitle(title: rawTitle, browserURL: activeBrowserURL, maxLength: 240)
        // Anti-shatter: ignore brief (<= 2.5s) transient empty OR bare app-name title flickers
        // from the same app process (e.g. Electron route changes or tab switches).
        let isBareNew = AccessibilityReader.isBareTitle(window, appName: appName)
        let hasRealExisting = session.map { !AccessibilityReader.isBareTitle($0.window, appName: appName) } ?? false
        if session?.bundleID == id && sessionPID == app.processIdentifier && isBareNew && hasRealExisting {
            emptyWindowTicks += 1
            if emptyWindowTicks <= 5, let existingWindow = session?.window {
                window = existingWindow
            }
        } else {
            emptyWindowTicks = 0
        }

        if session?.bundleID != id || sessionPID != app.processIdentifier || session?.window != window {
            flushObservedEdit()
            endSession()
            let event = JournalEvent(kind: .activity, start: now, bundleID: id,
                                     appName: appName, window: window)
            do { try store.insert(event) } catch { onError("Could not save an activity."); return }
            session = event
            sessionPID = app.processIdentifier
            lastHeartbeat = now
            nextOCR = now.addingTimeInterval(2)
            onLiveSession(event)
            onChange()
        } else if now.timeIntervalSince(lastHeartbeat) >= 5, let id = session?.id {
            do {
                try store.extend(id, to: now)
                session?.end = now
                lastHeartbeat = now
                onLiveSession(session)
            } catch { onError("Could not update an activity.") }
        }
        guard let session, let focus else {
            flushObservedEdit()
            clearText()
            return
        }
        // Always observe focus changes on the active app so clicking into an input box
        // captures its initial baseline at 0ms before fast Cmd+V paste or short Enter submit.
        let allowText = options.textEnabled && !AccessibilityReader.suppressesTextAreaEdits(bundleID: id)
        if allowText {
            valueObserver.observe(pid: app.processIdentifier, element: focus.canReadText ? focus.element : nil)
        }
        expireSuspendedDraftIfNeeded(now: now)
        if allowText && focus.canReadText {
            sampleText(focus, pid: app.processIdentifier, now: now)
        } else {
            fixtureStage("text", "focused element is not a supported text area")
            suspendOrFlushActiveDraft(sessionID: session.id, now: now)
        }
        if options.ocrEnabled, now >= nextOCR, ocrTask == nil, focus.canCaptureWindow,
           let target = focus.window, CGPreflightScreenCaptureAccess() {
            nextOCR = now.addingTimeInterval(15)
            scheduleOCR(session: session, pid: app.processIdentifier, target: target, at: now)
        }
    }

    private func setFileRecording(_ enabled: Bool) {
        let syncPath = options.syncFolderPath.trimmingCharacters(in: .whitespacesAndNewlines)
        let policyChanged = enabled && syncPath != activeSyncExclusion
        guard enabled != (fileGeneration != nil) || policyChanged else { return }
        activeSyncExclusion = syncPath
        fileGeneration = enabled ? UUID() : nil
        let policy = FileChangePolicy.desktop(extraExclusions: syncPath.isEmpty ? [] : [syncPath])
        fileMonitor.setRecording(fileGeneration, policy: policy)
    }

    private func handleFiles(_ update: FileChangeMonitor.Update, generation: UUID) {
        guard generation == fileGeneration, options.active, options.filesEnabled,
              suspended.isEmpty, !cachedScreenLocked else { return }
        switch update {
        case .started: break
        case .unavailable:
            onError("File monitoring could not start. Turn File Activity off and on to retry.")
        case .changes(let changes):
            do { try store.insertBatch(changes.map(\.journalEvent)); onChange() }
            catch { onError("Could not save file activity.") }
        }
    }

    private var inputAge: TimeInterval {
        [.keyDown, .leftMouseDown, .rightMouseDown, .mouseMoved, .scrollWheel].map {
            CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0)
        }.min() ?? .infinity
    }

    private func queryScreenLocked() -> Bool {
        // A launch can occur after the lock notification was sent.
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool == true
    }

    private func handleFocusElementChanged() {
        guard options.active, options.textEnabled, suspended.isEmpty, !cachedScreenLocked,
              let pid = sessionPID, let session, AXIsProcessTrusted(),
              !AccessibilityReader.suppressesTextAreaEdits(bundleID: session.bundleID),
              let focus = AccessibilityReader.focus(pid: pid, bundleID: session.bundleID) else { return }
        let now = Date()
        if focus.canReadText {
            sampleText(focus, pid: pid, now: now)
        } else {
            suspendOrFlushActiveDraft(sessionID: session.id, now: now)
        }
    }

    private func suspendOrFlushActiveDraft(sessionID: String, now: Date) {
        stopFastTextSampling()
        stopCommitKeyMonitor()
        field = nil
        fieldFocus = nil
        if textDraft.hasActiveContent {
            // Keep the draft alive briefly so copying text from elsewhere in the same window
            // and pasting back into the input box does not split or drop the pasted words.
            if let existing = suspendedDraft, existing.sessionID != sessionID {
                flushSuspendedDraft()
            }
            suspendedDraft = SuspendedDraft(draft: textDraft, sessionID: sessionID, suspendedAt: now)
            textDraft.reset(to: "")
        }
    }

    private func expireSuspendedDraftIfNeeded(now: Date) {
        guard let suspendedDraft else { return }
        if suspendedDraft.sessionID != session?.id || now.timeIntervalSince(suspendedDraft.suspendedAt) >= 20 {
            flushSuspendedDraft()
        }
    }

    private func flushSuspendedDraft() {
        guard var suspended = suspendedDraft else { return }
        suspendedDraft = nil
        let action = suspended.draft.finalize(now: Date())
        applyDraftAction(action)
    }

    private func sampleText(_ focus: FocusSnapshot, pid: pid_t, now: Date) {
        guard let next = focus.element, let state = AccessibilityReader.readTextState(focus) else {
            fixtureStage("text", "text area did not return a readable value")
            if let session {
                suspendOrFlushActiveDraft(sessionID: session.id, now: now)
            } else {
                flushObservedEdit()
                clearText()
            }
            return
        }
        let text = state.committed
        if field.map({ CFEqual($0, next) }) != true {
            if field != nil && (textDraft.isContinuation(of: text) || textDraft.isContinuation(of: state.raw)) {
                // Electron/web editors sometimes swap AXUIElement handles mid-sentence.
                field = next
                fieldFocus = focus
                activeFieldIsAddressBar = focus.isAddressBar
                valueObserver.observe(pid: pid, element: next)
                ensureCommitKeyMonitor()
            } else if let suspended = suspendedDraft,
                      suspended.sessionID == session?.id,
                      now.timeIntervalSince(suspended.suspendedAt) < 20,
                      (suspended.draft.isContinuation(of: text) || suspended.draft.isContinuation(of: state.raw)) {
                // User briefly unfocused to copy/paste and returned to the exact same draft!
                textDraft = suspended.draft
                suspendedDraft = nil
                field = next
                fieldFocus = focus
                activeFieldIsAddressBar = focus.isAddressBar
                valueObserver.observe(pid: pid, element: next)
                ensureCommitKeyMonitor()
            } else {
                flushSuspendedDraft()
                flushObservedEdit()
                field = next
                fieldFocus = focus
                activeFieldIsAddressBar = focus.isAddressBar
                valueObserver.observe(pid: pid, element: next)
                ensureCommitKeyMonitor()
                textDraft.reset(to: text)
                fixtureStage("text", "read text and set a baseline")
                return
            }
        } else {
            fieldFocus = focus
            activeFieldIsAddressBar = focus.isAddressBar
            valueObserver.observe(pid: pid, element: next)
            ensureCommitKeyMonitor()
        }
        processTextObservation(committed: state.committed, raw: state.raw, isComposing: state.isComposing, now: now)
    }

    private func sampleActiveFieldImmediately() {
        guard options.active, options.textEnabled, suspended.isEmpty, !cachedScreenLocked else { return }
        if let fieldFocus, fieldFocus.canReadText,
           let state = AccessibilityReader.readTextState(fieldFocus) {
            processTextObservation(committed: state.committed, raw: state.raw, isComposing: state.isComposing, now: Date())
            return
        }
        // Only refresh focus as a fallback when an active text field handle went stale (e.g. Electron swap),
        // rate-limited so transient AX failures never trigger rapid full focus tree walks.
        guard fieldFocus != nil, let pid = sessionPID, AXIsProcessTrusted() else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        guard uptime - lastFallbackFocusRefresh >= 0.25 else { return }
        lastFallbackFocusRefresh = uptime
        guard let fresh = AccessibilityReader.focus(pid: pid, bundleID: session?.bundleID), fresh.canReadText,
              let element = fresh.element,
              let state = AccessibilityReader.readTextState(fresh) else { return }
        field = element
        fieldFocus = fresh
        activeFieldIsAddressBar = fresh.isAddressBar
        valueObserver.observe(pid: pid, element: element)
        processTextObservation(committed: state.committed, raw: state.raw, isComposing: state.isComposing, now: Date())
    }

    private func processTextObservation(committed: String, raw: String, isComposing: Bool, now: Date) {
        let changed = committed != textDraft.lastSeen || raw != textDraft.lastRaw
        if changed {
            fixtureStage("text", "observed text change")
            ensureFastTextSampling()
        } else if let lastEdit = textDraft.lastEdit, now.timeIntervalSince(lastEdit) > 4.0 {
            stopFastTextSampling()
        }
        let sentTrigger = lastReturnPressedAt.map { now.timeIntervalSince($0) <= 0.6 } ?? false
        let action = textDraft.observe(text: committed, rawText: raw, now: now, isComposing: isComposing, sentTrigger: sentTrigger)
        applyDraftAction(action)
    }

    /// Passive wake-up on commit/send key timings (Return, Space, 1-9) to trigger an immediate
    /// Accessibility value read before Electron/chat boxes clear on submit. Never reads or stores keystrokes.
    private func ensureCommitKeyMonitor() {
        guard commitKeyMonitor == nil, fixtureWindow == nil else { return }
        let commitKeyCodes: Set<UInt16> = [
            36, 76, // Return, Keypad Enter
            49,     // Space (IME commit)
            18, 19, 20, 21, 23, 22, 26, 28, 25 // 1-9 (IME candidate selection)
        ]
        commitKeyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let code = event.keyCode
            guard commitKeyCodes.contains(code) else { return }
            MainActor.assumeIsolated {
                guard let self, self.field != nil else { return }
                if code == 36 || code == 76 {
                    self.lastReturnPressedAt = Date()
                    // Sample immediately before the app clears the input, then verify submit clear 50ms later.
                    self.sampleActiveFieldImmediately()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                        self?.sampleActiveFieldImmediately()
                    }
                } else {
                    // Sample 25ms after Space / candidate digit so committed IME text is captured before Enter.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in
                        self?.sampleActiveFieldImmediately()
                    }
                }
            }
        }
    }

    private func stopCommitKeyMonitor() {
        if let monitor = commitKeyMonitor {
            NSEvent.removeMonitor(monitor)
            commitKeyMonitor = nil
        }
    }

    private func ensureFastTextSampling() {
        guard fastTextTimer == nil else { return }
        let timer = Timer(timeInterval: 0.2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sampleActiveFieldImmediately() }
        }
        RunLoop.main.add(timer, forMode: .common)
        fastTextTimer = timer
    }

    private func stopFastTextSampling() {
        fastTextTimer?.invalidate()
        fastTextTimer = nil
    }

    private func flushObservedEdit() {
        flushSuspendedDraft()
        let action = textDraft.finalize(now: Date())
        applyDraftAction(action)
    }

    private func applyDraftAction(_ action: TextDraftBuffer.Action) {
        guard case let .upsert(existingID, body, date, finalized) = action, let session else { return }
        // Ignore auto-populated browser URLs in address bars (tab switches, NTP redirects),
        // while keeping genuine typed search queries.
        if activeFieldIsAddressBar && FocusSnapshot.looksLikeAutoFilledAddress(body) {
            return
        }
        if let existingID {
            do {
                try store.updateEventBody(existingID, body: body, end: date)
                lastCommittedEdit = (existingID, session.id, body, date)
                onChange()
                fixtureStage("text", "updated text change in journal")
            } catch {
                onError("Could not update captured text.")
            }
        } else if let prev = lastCommittedEdit,
                  prev.sessionID == session.id,
                  date.timeIntervalSince(prev.at) <= 12,
                  Self.isQuickCorrection(previous: prev.body, current: body) {
            // Merge rapid typo retries (e.g. "/boot" -> "/bo" -> "/boost" or "luni" -> "lumi") in-place.
            do {
                try store.updateEventBody(prev.id, body: body, end: date)
                lastCommittedEdit = (prev.id, session.id, body, date)
                if !finalized { textDraft.activeEditID = prev.id }
                onChange()
                fixtureStage("text", "merged quick typo correction in journal")
            } catch {
                onError("Could not update captured text.")
            }
        } else {
            let event = JournalEvent(kind: .edit, start: date, end: date, bundleID: session.bundleID,
                                     appName: session.appName, window: session.window, body: body, sessionID: session.id)
            do {
                try store.insert(event)
                lastCommittedEdit = (event.id, session.id, body, date)
                if !finalized { textDraft.activeEditID = event.id }
                onChange()
                fixtureStage("text", "submitted text change to journal")
            } catch {
                onError("Could not save captured content.")
            }
        }
    }

    /// Detects rapid in-place typo/prefix retries like `/boot` -> `/bo` -> `/boost` or `luni` -> `lumi`.
    nonisolated static func isQuickCorrection(previous: String, current: String) -> Bool {
        let a = previous.trimmingCharacters(in: .whitespacesAndNewlines)
        let b = current.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !a.isEmpty, !b.isEmpty, a != b,
              a.count <= 40, b.count <= 40,
              !a.contains("\n"), !b.contains("\n") else {
            return false
        }
        let minLen = min(a.count, b.count)
        guard minLen >= 2 else { return false }
        if a.hasPrefix(b) || b.hasPrefix(a) { return true }
        let sharedPrefix = zip(a, b).prefix(while: { $0 == $1 }).count
        guard sharedPrefix >= 2 else { return false }
        return levenshteinDistance(Array(a), Array(b)) <= 2
    }

    private nonisolated static func levenshteinDistance(_ a: [Character], _ b: [Character]) -> Int {
        var prev = Array(0...b.count)
        var curr = Array(repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            curr[0] = i
            for j in 1...b.count {
                let cost = a[i - 1] == b[j - 1] ? 0 : 1
                curr[j] = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
            }
            swap(&prev, &curr)
        }
        return prev[b.count]
    }

    private func clearText() {
        stopFastTextSampling()
        stopCommitKeyMonitor()
        valueObserver.stop()
        field = nil
        fieldFocus = nil
        activeFieldIsAddressBar = false
        suspendedDraft = nil
        lastReturnPressedAt = nil
        lastCommittedEdit = nil
        textDraft.reset(to: "")
    }

    private func scheduleOCR(session: JournalEvent, pid: pid_t, target: FocusedWindow, at date: Date) {
        let token = UUID()
        let previous = lastFingerprint
        fixtureStage("ocr", "requested window capture")
        ocrToken = token
        ocrTask = Task { [weak self] in
            defer {
                if let self, self.ocrToken == token { self.ocrTask = nil; self.ocrToken = nil }
            }
            do {
                let snapshot = try await ScreenTextReader.read(pid: pid, target: target, previous: previous)
                guard let self, !Task.isCancelled, self.ocrToken == token, self.session?.id == session.id,
                      self.options.active, self.suspended.isEmpty, !self.cachedScreenLocked, CGPreflightScreenCaptureAccess(),
                      self.fixtureWindow != nil || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                      let focus = AccessibilityReader.focus(pid: pid, bundleID: session.bundleID),
                      focus.canCaptureWindow, let current = focus.window,
                      abs(current.frame.width - target.frame.width) <= 12,
                      abs(current.frame.height - target.frame.height) <= 12,
                      (target.title.isEmpty || current.title.isEmpty || current.title == target.title)
                else { return }
                guard let snapshot else {
                    self.fixtureStage("ocr", "window match absent or screenshot unchanged")
                    return
                }
                self.lastFingerprint = snapshot.fingerprint
                let trimmed = snapshot.text.trimmingCharacters(in: .whitespacesAndNewlines)
                let dedupeKey = snapshot.structured.contentDedupeKey
                guard !trimmed.isEmpty, !dedupeKey.isEmpty, dedupeKey != self.lastOCR else { return }
                self.lastOCR = dedupeKey
                // If the active session only had a bare/empty window title, enrich it in-place from the OCR header!
                var updatedSession = session
                if AccessibilityReader.isBareTitle(session.window, appName: session.appName),
                   let inferred = ScreenTextReader.extractTitleHint(from: snapshot.structured, appName: session.appName) {
                    try? self.store.updateActivityWindow(session.id, window: inferred)
                    updatedSession.window = inferred
                    if self.session?.id == session.id {
                        self.session?.window = inferred
                        self.onLiveSession(self.session)
                    }
                }
                self.insertContent(trimmed, kind: .ocr, at: date, session: updatedSession, meta: snapshot.structured.encodedJSON())
                self.fixtureStage("ocr", "submitted OCR text to journal")
            } catch {
                // Windows may disappear between enumeration and capture; try again on the next sample.
                self?.fixtureStage("ocr", "screen capture or recognition failed")
            }
        }
    }

    private func insertContent(_ body: String, kind: EventKind, at date: Date, session: JournalEvent, meta: String? = nil) {
        let event = JournalEvent(kind: kind, start: date, bundleID: session.bundleID, appName: session.appName,
                                 window: session.window, body: body, sessionID: session.id, meta: meta)
        do { try store.insert(event); onChange() } catch { onError("Could not save captured content.") }
    }

    private func fixtureStage(_ channel: String, _ stage: String) {
        guard fixtureWindow != nil, fixtureStages[channel] != stage else { return }
        fixtureStages[channel] = stage
        Self.fixtureLogger.notice("\(channel, privacy: .public): \(stage, privacy: .public)")
    }

    private func endSession() {
        flushObservedEdit()
        clearText()
        ocrTask?.cancel(); ocrTask = nil; ocrToken = nil
        lastOCR = ""
        lastFingerprint = nil
        guard let old = session else { return }
        session = nil; sessionPID = nil
        onLiveSession(nil)
        // Never add locked/sleep time, even if delivery of a workspace event is delayed.
        let end = min(Date(), max(old.end, lastHeartbeat.addingTimeInterval(5)))
        do { try store.extend(old.id, to: end); onChange() } catch { onError("Could not close an activity.") }
    }
}
