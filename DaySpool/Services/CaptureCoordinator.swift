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
    private var fastTextTimer: Timer?
    private var commitKeyMonitor: Any?
    private var lastReturnPressedAt: Date?
    private var suspendedDraft: SuspendedDraft?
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
        guard !screenLocked else { setFileRecording(false); endSession(); return }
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
        let focus = AXIsProcessTrusted() ? AccessibilityReader.focus(pid: app.processIdentifier) : nil
        if let fixtureWindow, focus?.window?.title != fixtureWindow {
            fixtureStage("window", "waiting for exact accessible fixture window")
            endSession()
            return
        }
        fixtureStage("window", "matched the fixture window")
        let title = focus.flatMap { !$0.isProtected ? $0.window?.title : nil } ?? ""
        // Protected fields suppress all content and start a new metadata-only segment.
        let window = String(title.prefix(240))
        if session?.bundleID != id || sessionPID != app.processIdentifier || session?.window != window {
            flushObservedEdit()
            endSession()
            let event = JournalEvent(kind: .activity, start: now, bundleID: id,
                                     appName: app.localizedName ?? id, window: window)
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
        if options.textEnabled {
            valueObserver.observe(pid: app.processIdentifier, element: focus.canReadText ? focus.element : nil)
        }
        expireSuspendedDraftIfNeeded(now: now)
        if options.textEnabled && focus.canReadText {
            sampleText(focus, pid: app.processIdentifier, now: now)
        } else {
            fixtureStage("text", "focused element is not a supported text area")
            suspendOrFlushActiveDraft(sessionID: session.id, now: now)
        }
        if options.ocrEnabled, now >= nextOCR, ocrTask == nil, focus.canCaptureWindow,
           let target = focus.window, CGPreflightScreenCaptureAccess() {
            nextOCR = now.addingTimeInterval(30)
            scheduleOCR(session: session, pid: app.processIdentifier, target: target, at: now)
        }
    }

    private func setFileRecording(_ enabled: Bool) {
        guard enabled != (fileGeneration != nil) else { return }
        fileGeneration = enabled ? UUID() : nil
        fileMonitor.setRecording(fileGeneration)
    }

    private func handleFiles(_ update: FileChangeMonitor.Update, generation: UUID) {
        guard generation == fileGeneration, options.active, options.filesEnabled,
              suspended.isEmpty, !screenLocked else { return }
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

    private var screenLocked: Bool {
        // A launch can occur after the lock notification was sent.
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any] else { return true }
        return session["CGSSessionScreenIsLocked"] as? Bool == true
    }

    private func handleFocusElementChanged() {
        guard options.active, options.textEnabled, suspended.isEmpty, !screenLocked,
              let pid = sessionPID, let session, AXIsProcessTrusted(),
              let focus = AccessibilityReader.focus(pid: pid) else { return }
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
                valueObserver.observe(pid: pid, element: next)
                ensureCommitKeyMonitor()
            } else {
                flushSuspendedDraft()
                flushObservedEdit()
                field = next
                fieldFocus = focus
                valueObserver.observe(pid: pid, element: next)
                ensureCommitKeyMonitor()
                textDraft.reset(to: text)
                fixtureStage("text", "read text and set a baseline")
                return
            }
        } else {
            fieldFocus = focus
            valueObserver.observe(pid: pid, element: next)
            ensureCommitKeyMonitor()
        }
        processTextObservation(committed: state.committed, raw: state.raw, isComposing: state.isComposing, now: now)
    }

    private func sampleActiveFieldImmediately() {
        guard options.active, options.textEnabled, suspended.isEmpty, !screenLocked else { return }
        if let fieldFocus, fieldFocus.canReadText,
           let state = AccessibilityReader.readTextState(fieldFocus) {
            processTextObservation(committed: state.committed, raw: state.raw, isComposing: state.isComposing, now: Date())
            return
        }
        // If Electron/web replaced the AXUIElement handle, refresh focus once.
        guard let pid = sessionPID, AXIsProcessTrusted(),
              let fresh = AccessibilityReader.focus(pid: pid), fresh.canReadText,
              let element = fresh.element,
              let state = AccessibilityReader.readTextState(fresh) else { return }
        field = element
        fieldFocus = fresh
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
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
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
        if let existingID {
            do {
                try store.updateEventBody(existingID, body: body, end: date)
                onChange()
                fixtureStage("text", "updated text change in journal")
            } catch {
                onError("Could not update captured text.")
            }
        } else {
            let event = JournalEvent(kind: .edit, start: date, end: date, bundleID: session.bundleID,
                                     appName: session.appName, window: session.window, body: body, sessionID: session.id)
            do {
                try store.insert(event)
                if !finalized { textDraft.activeEditID = event.id }
                onChange()
                fixtureStage("text", "submitted text change to journal")
            } catch {
                onError("Could not save captured content.")
            }
        }
    }

    private func clearText() {
        stopFastTextSampling()
        stopCommitKeyMonitor()
        valueObserver.stop()
        field = nil
        fieldFocus = nil
        suspendedDraft = nil
        lastReturnPressedAt = nil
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
                      self.options.active, self.suspended.isEmpty, !self.screenLocked, CGPreflightScreenCaptureAccess(),
                      self.fixtureWindow != nil || NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
                      let focus = AccessibilityReader.focus(pid: pid), focus.canCaptureWindow, focus.window == target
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
                self.insertContent(trimmed, kind: .ocr, at: date, session: session, meta: snapshot.structured.encodedJSON())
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
