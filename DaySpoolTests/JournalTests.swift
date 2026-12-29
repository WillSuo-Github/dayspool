import AppKit
import Foundation
import SQLite3
import XCTest
@testable import DaySpool

final class JournalTests: XCTestCase {
    func testTextDeltaHandlesChineseAndReplacements() {
        XCTAssertEqual(TextEdit.inserted(from: "昨天明天", to: "昨天你好🌱明天"), "你好🌱")
        XCTAssertEqual(TextEdit.inserted(from: "a旧b", to: "a新b"), "新")
        XCTAssertNil(TextEdit.inserted(from: "a新b", to: "ab"))
    }

    func testReportQueueOrdersDependenciesAndDeduplicatesAcrossScans() throws {
        let store = try JournalStore(path: ":memory:")
        let cal = utcCalendar
        let time = date("2026-11-02T08:30:00Z")
        let now = date("2026-11-09T00:00:00Z")
        let event = JournalEvent(kind: .activity, start: time, end: time.addingTimeInterval(60),
                                 bundleID: "com.apple.TextEdit", appName: "TextEdit")
        try store.insert(event)
        XCTAssertTrue(try store.enqueueClosed(now: now, calendar: cal))
        XCTAssertFalse(try store.enqueueClosed(now: now.addingTimeInterval(10), calendar: cal))
        XCTAssertEqual(try store.reports().count, 2)
        for kind in ReportKind.activeCases {
            let job = try XCTUnwrap(store.due(now: now))
            XCTAssertEqual(job.period.kind, kind)
            try store.save(.init(items: []), for: job.period)
        }
        XCTAssertNil(try store.due(now: now))
    }

    func testScheduledReportsSkipOldAndManualPeriods() throws {
        let store = try JournalStore(path: ":memory:")
        let legacyHour = ReportPeriod(kind: .hour, start: date("2026-11-10T08:00:00Z"), end: date("2026-11-10T09:00:00Z"))
        let oldDay = ReportPeriod(kind: .day, start: date("2026-11-09T00:00:00Z"), end: date("2026-11-10T00:00:00Z"))
        let nextDay = ReportPeriod(kind: .day, start: date("2026-11-10T00:00:00Z"), end: date("2026-11-11T00:00:00Z"))
        let manualDay = ReportPeriod(kind: .day, start: date("2026-11-10T00:00:00Z"),
                                     end: date("2026-11-10T18:00:00Z"), isManual: true)
        let week = ReportPeriod(kind: .week, start: date("2026-11-09T00:00:00Z"), end: date("2026-11-16T00:00:00Z"))
        let cutoff = date("2026-11-10T12:00:00Z")
        try [legacyHour, oldDay, nextDay, manualDay, week].forEach(store.enqueue)
        // Legacy `.hour`, pre-cutoff `oldDay`, and manual periods are skipped; `nextDay` runs before `week`.
        XCTAssertEqual(try store.due(now: week.end, after: cutoff)?.period, nextDay)
        try store.save(.init(items: []), for: nextDay)
        XCTAssertEqual(try store.due(now: week.end, after: cutoff)?.period, week)
        XCTAssertEqual(try store.reports(kind: .day, inside: week, after: cutoff).map(\.period), [nextDay])
        XCTAssertEqual(try store.reports(kind: .day).filter { $0.period.isManual }.map(\.period), [manualDay])
    }

    func testDeleteRemovesChildAndInvalidatesAllDerivedReports() throws {
        let store = try JournalStore(path: ":memory:")
        let start = date("2026-11-02T08:30:00Z")
        let now = date("2026-11-09T00:00:00Z")
        let first = JournalEvent(kind: .activity, start: start, bundleID: "com.apple.TextEdit", appName: "TextEdit")
        let typed = JournalEvent(kind: .edit, start: start.addingTimeInterval(3), bundleID: first.bundleID,
                                 appName: first.appName, body: "私有文字", sessionID: first.id)
        let second = JournalEvent(kind: .activity, start: start.addingTimeInterval(120), bundleID: "test", appName: "Second")
        try [first, typed, second].forEach(store.insert)
        try store.enqueueClosed(now: now, calendar: utcCalendar)
        for report in try store.reports() {
            try store.save(.init(items: [.init(project: "Project", update: "Update", status: .observed,
                                              evidenceIDs: [typed.id])]), for: report.period)
        }
        try store.remove(first)
        XCTAssertNil(try store.event(id: typed.id))
        XCTAssertEqual(try store.recent().map(\.id), [second.id])
        let invalidated = try store.reports()
        XCTAssertEqual(invalidated.count, 2)
        XCTAssertTrue(invalidated.allSatisfy { $0.state == .pending && $0.content == nil })
    }

    func testEvidenceIDsCannotBeInvented() throws {
        let output = ReportContent(items: [.init(project: "X", update: "Y", status: .observed,
                                                 evidenceIDs: ["fake", "real", "real"])])
        XCTAssertEqual(try ReportGenerator.validate(output, allowed: ["real"]).items.first?.evidenceIDs, ["real"])
        XCTAssertThrowsError(try ReportGenerator.validate(output, allowed: []))
    }

    func testCalendarBackfillsHoursThroughDST() {
        var cal = Calendar(identifier: .iso8601)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let periods = ReportCalendar.closedPeriods(kind: .hour, first: date("2026-11-01T04:00:00Z"),
                                                   now: date("2026-11-02T05:00:00Z"), calendar: cal)
        XCTAssertEqual(periods.count, 25)
        XCTAssertEqual(Set(periods.map(\.id)).count, 25)
    }

    @MainActor
    func testVisionRecognizesTextFromSyntheticWindowImage() throws {
        let image = NSImage(size: NSSize(width: 840, height: 240), flipped: false) { bounds in
            NSColor.white.setFill()
            bounds.fill()
            ("DaySpool 4827" as NSString).draw(at: NSPoint(x: 36, y: 89), withAttributes: [
                .font: NSFont.systemFont(ofSize: 64, weight: .bold), .foregroundColor: NSColor.black
            ])
            return true
        }
        let bitmap = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let text = try ScreenTextReader.recognizeText(in: bitmap)
        XCTAssertTrue(text.localizedCaseInsensitiveContains("DaySpool 4827"), text)
    }

    func testDaySummaryComputesAppUsageHourlyBucketsAndCounts() throws {
        let store = try JournalStore(path: ":memory:")
        let cal = utcCalendar
        let day = date("2026-11-10T00:00:00Z")

        let session1 = JournalEvent(
            id: "s1", kind: .activity,
            start: date("2026-11-10T09:30:00Z"), end: date("2026-11-10T10:15:00Z"),
            bundleID: "com.apple.dt.Xcode", appName: "Xcode", window: "DaySpool"
        )
        let edit1 = JournalEvent(
            id: "e1", kind: .edit,
            start: date("2026-11-10T09:45:00Z"),
            bundleID: "com.apple.dt.Xcode", appName: "Xcode", window: "DaySpool",
            body: "func summary()", sessionID: "s1"
        )
        let session2 = JournalEvent(
            id: "s2", kind: .activity,
            start: date("2026-11-10T10:20:00Z"), end: date("2026-11-10T10:40:00Z"),
            bundleID: "com.google.Chrome", appName: "Chrome", window: "Docs"
        )
        let file1 = FileChange(action: .modified, path: "/Users/example/notes.md",
                               firstSeen: date("2026-11-10T11:00:00Z"),
                               lastSeen: date("2026-11-10T11:00:00Z"), notifications: 1).journalEvent
        try store.insertBatch([session1, edit1, session2, file1])

        let summary = try store.daySummary(for: day, calendar: cal)
        XCTAssertEqual(summary.totalActiveSeconds, 65 * 60, accuracy: 0.1)
        XCTAssertEqual(summary.appUsage.count, 2)
        XCTAssertEqual(summary.appUsage.first?.appName, "Xcode")
        XCTAssertEqual(summary.appUsage.first?.duration ?? 0, 45 * 60, accuracy: 0.1)
        XCTAssertEqual(summary.hourlyActivity[9].activeSeconds, 30 * 60, accuracy: 0.1)
        XCTAssertEqual(summary.hourlyActivity[10].activeSeconds, 35 * 60, accuracy: 0.1)
        XCTAssertEqual(summary.hourlyActivity[10].topAppName, "Chrome")
        XCTAssertEqual(summary.activityCount, 2)
        XCTAssertEqual(summary.editCount, 1)
        XCTAssertEqual(summary.fileCount, 1)

        // Child events attached to session 1
        let children = try store.childEvents(forSessionID: "s1")
        XCTAssertEqual(children.map(\.id), ["e1"])

        // Multi-kind and bundle filtering
        let nonFiles = try store.queryEvents(kinds: [.activity, .edit, .ocr])
        XCTAssertEqual(nonFiles.count, 3)
        let xcodeOnly = try store.queryEvents(kinds: [.activity, .edit], bundleID: "com.apple.dt.Xcode")
        XCTAssertEqual(xcodeOnly.count, 2)
    }

    func testRemoveNonexistentEventDoesNotFailOnNullMaxEnd() throws {
        let store = try JournalStore(path: ":memory:")
        let ghost = JournalEvent(id: "missing", kind: .activity, start: date("2026-11-10T09:00:00Z"),
                                 bundleID: "com.apple.Safari", appName: "Safari")
        XCTAssertNoThrow(try store.remove(ghost))
    }

    func testFocusSnapshotProtectionRules() {
        let normalWindow = FocusedWindow(title: "GitHub - DaySpool", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let textFieldFocus = FocusSnapshot(window: normalWindow, element: nil, role: kAXTextFieldRole as String, subrole: nil)
        XCTAssertFalse(textFieldFocus.isProtected)
        XCTAssertTrue(textFieldFocus.canReadText)
        XCTAssertTrue(textFieldFocus.canCaptureWindow)

        // WeChat / custom-canvas apps often expose nil or AXUnknown focused element; OCR must still work.
        let wechatWindow = FocusedWindow(title: "Weixin", frame: CGRect(x: 0, y: 0, width: 900, height: 700))
        let wechatNilFocus = FocusSnapshot(window: wechatWindow, element: nil, role: nil, subrole: nil)
        XCTAssertTrue(wechatNilFocus.canCaptureWindow)
        XCTAssertFalse(wechatNilFocus.canReadText)
        let wechatUnknownFocus = FocusSnapshot(window: wechatWindow, element: nil, role: kAXUnknownRole as String, subrole: nil)
        XCTAssertTrue(wechatUnknownFocus.canCaptureWindow)

        // Sensitive hints block both text reading and window OCR even without AXSecureTextField subrole.
        let passwordHintFocus = FocusSnapshot(window: normalWindow, element: nil, role: kAXTextFieldRole as String,
                                              subrole: nil, fieldHint: "Enter your password")
        XCTAssertTrue(passwordHintFocus.isProtected)
        XCTAssertFalse(passwordHintFocus.canReadText)
        XCTAssertFalse(passwordHintFocus.canCaptureWindow)

        let otpHintFocus = FocusSnapshot(window: normalWindow, element: nil, role: kAXTextFieldRole as String,
                                         subrole: nil, fieldHint: "请输入验证码")
        XCTAssertTrue(otpHintFocus.isProtected)

        let secureFocus = FocusSnapshot(window: normalWindow, element: nil, role: kAXTextFieldRole as String,
                                        subrole: kAXSecureTextFieldSubrole as String)
        XCTAssertTrue(secureFocus.isProtected)
        XCTAssertFalse(secureFocus.canReadText)
        XCTAssertFalse(secureFocus.canCaptureWindow)

        let privateWindow = FocusedWindow(title: "New Tab - Incognito", frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        let privateFocus = FocusSnapshot(window: privateWindow, element: nil, role: kAXTextAreaRole as String, subrole: nil)
        XCTAssertTrue(privateFocus.isProtected)
        XCTAssertFalse(privateFocus.canReadText)
        XCTAssertFalse(privateFocus.canCaptureWindow)

        let addressBarFocus = FocusSnapshot(window: normalWindow, element: nil, role: kAXTextFieldRole as String,
                                            subrole: nil, fieldHint: "Address and search bar")
        XCTAssertFalse(addressBarFocus.isProtected)
        XCTAssertTrue(addressBarFocus.isAddressBar)
        XCTAssertTrue(addressBarFocus.canReadText)
    }

    func testScreenFingerprintSimilaritySkipsTinyJitterButDetectsRealChanges() {
        let base = Data(repeating: 120, count: 1024)
        XCTAssertTrue(ScreenTextReader.fingerprintsAreSimilar(base, base))

        // Tiny cursor blink / clock minute tick (2 changed cells) -> visually unchanged
        var jitter = base
        jitter[10] = 140
        jitter[11] = 100
        XCTAssertTrue(ScreenTextReader.fingerprintsAreSimilar(base, jitter))

        // New paragraph / scroll (20 changed cells) -> triggers fresh OCR
        var scrolled = base
        for i in 100..<120 {
            scrolled[i] = 150
        }
        XCTAssertFalse(ScreenTextReader.fingerprintsAreSimilar(base, scrolled))
    }

    func testTextDraftBufferUpdatesInPlaceAcrossIMEAndPreservesOnSend() throws {
        var draft = TextDraftBuffer(pauseCommitInterval: 2.0, checkpointInterval: 6.0, sessionSplitInterval: 20.0)
        let t0 = date("2026-11-10T15:35:00Z")
        draft.reset(to: "")

        // Start typing
        XCTAssertEqual(draft.observe(text: "算了 我觉着有点丑呢", now: t0, isComposing: false), .none)

        // Pause 2.5s -> inserts initial draft
        let firstCommit = draft.observe(text: "算了 我觉着有点丑呢", now: t0.addingTimeInterval(2.5), isComposing: false)
        XCTAssertEqual(firstCommit, .upsert(existingID: nil, body: "算了 我觉着有点丑呢", at: t0, finalized: false))
        draft.activeEditID = "edit-1"

        // User resumes typing Pinyin IME ("bwo") while composing -> MUST NOT commit raw Pinyin
        XCTAssertEqual(
            draft.observe(text: "算了 我觉着有点丑呢 换成 bwo", now: t0.addingTimeInterval(9.0), isComposing: true),
            .none
        )

        // User selects candidate -> checkpoint immediately updates "edit-1" in-place (replacing any partial draft)
        let afterIME = draft.observe(text: "算了 我觉着有点丑呢 换成 别的风格", now: t0.addingTimeInterval(9.5), isComposing: false)
        XCTAssertEqual(
            afterIME,
            .upsert(existingID: "edit-1", body: "算了 我觉着有点丑呢 换成 别的风格", at: t0.addingTimeInterval(9.5), finalized: false)
        )

        // User hits Enter/Send (input clears to "") -> already up-to-date, resets cleanly for next message
        let onSend = draft.observe(text: "", now: t0.addingTimeInterval(10.0), isComposing: false)
        XCTAssertEqual(onSend, .none)
        XCTAssertNil(draft.activeEditID)

        // Fast message typed and sent immediately (< 2s) is preserved on Send without losing final words
        XCTAssertEqual(draft.observe(text: "马上发送", now: t0.addingTimeInterval(11.0), isComposing: false), .none)
        let fastSend = draft.observe(text: "", now: t0.addingTimeInterval(11.5), isComposing: false)
        XCTAssertEqual(
            fastSend,
            .upsert(existingID: nil, body: "马上发送", at: t0.addingTimeInterval(11.0), finalized: true)
        )
        XCTAssertNil(draft.activeEditID)

        // Single character typed and backspaced to empty does not create junk
        XCTAssertEqual(draft.observe(text: "a", now: t0.addingTimeInterval(12.0), isComposing: false), .none)
        XCTAssertEqual(draft.observe(text: "", now: t0.addingTimeInterval(12.5), isComposing: false), .none)

        // Verify store in-place body update works end-to-end
        let store = try JournalStore(path: ":memory:")
        let edit = JournalEvent(id: "edit-1", kind: .edit, start: t0, bundleID: "com.t3", appName: "T3 Code", body: "算了 我觉着有点丑呢")
        try store.insert(edit)
        try store.updateEventBody("edit-1", body: "算了 我觉着有点丑呢 换成 别的风格", end: t0.addingTimeInterval(9.5))
        let updated = try XCTUnwrap(store.event(id: "edit-1"))
        XCTAssertEqual(updated.body, "算了 我觉着有点丑呢 换成 别的风格")
        XCTAssertEqual(updated.end, t0.addingTimeInterval(9.5))
    }

    func testTextDraftBufferDetectsElectronIMEAndContinuation() {
        XCTAssertTrue(TextDraftBuffer.looksLikePendingIME("让用户能yi mu"))
        XCTAssertTrue(TextDraftBuffer.looksLikePendingIME("没有c"))
        XCTAssertTrue(TextDraftBuffer.looksLikePendingIME("换成 bwo"))
        XCTAssertFalse(TextDraftBuffer.looksLikePendingIME("一目了然的看到"))
        XCTAssertFalse(TextDraftBuffer.looksLikePendingIME("hello world"))

        var draft = TextDraftBuffer()
        let t0 = date("2026-11-10T15:46:00Z")
        draft.reset(to: "")
        _ = draft.observe(text: "现在的时间流我觉着", now: t0, isComposing: false)
        XCTAssertTrue(draft.isContinuation(of: "现在的时间流我觉着有点太复杂了"))
        XCTAssertFalse(draft.isContinuation(of: "完全不同的新输入框"))

        // Even if app fails to report AXMarkedTextRange, heuristic defers Pinyin tail for imeGraceInterval
        XCTAssertEqual(
            draft.observe(text: "现在的时间流我觉着没有c", now: t0.addingTimeInterval(1.0), isComposing: false),
            .none
        )
        XCTAssertEqual(
            draft.observe(text: "现在的时间流我觉着没有c", now: t0.addingTimeInterval(3.8), isComposing: false),
            .none
        )

        // Stripping AXMarkedTextRange removes uncommitted Chinese inline preview cleanly
        let raw = "然后冲洗爸爸给你我"
        XCTAssertEqual(AccessibilityReader.stripMarkedRange(from: raw, location: 2, length: 7), "然后")
        // Out-of-bounds marked range fails safely without crashing
        XCTAssertEqual(AccessibilityReader.stripMarkedRange(from: raw, location: 99, length: 5), raw)

        // Lexical/ProseMirror empty "\n" on Enter preserves final word (including rapid CJK inline commit)
        var chatDraft = TextDraftBuffer(pauseCommitInterval: 2.0, checkpointInterval: 15.0, sessionSplitInterval: 60.0)
        chatDraft.reset(to: "\n")
        _ = chatDraft.observe(text: "嘶感觉还是没有一种高级感呢", rawText: "嘶感觉还是没有一种高级感呢", now: t0, isComposing: false)
        let first = chatDraft.observe(text: "嘶感觉还是没有一种高级感呢", rawText: "嘶感觉还是没有一种高级感呢", now: t0.addingTimeInterval(2.5), isComposing: false)
        XCTAssertEqual(first, .upsert(existingID: nil, body: "嘶感觉还是没有一种高级感呢", at: t0, finalized: false))
        chatDraft.activeEditID = "chat-1"

        // User types " 奇怪" (inline CJK preview) then hits Space+Enter faster than AX clears marked text, clearing box to "\n"
        XCTAssertEqual(
            chatDraft.observe(text: "嘶感觉还是没有一种高级感呢 ", rawText: "嘶感觉还是没有一种高级感呢 奇怪", now: t0.addingTimeInterval(4.0), isComposing: true),
            .none
        )
        let onLexicalSend = chatDraft.observe(text: "\n", rawText: "\n", now: t0.addingTimeInterval(4.1), isComposing: false)
        XCTAssertEqual(
            onLexicalSend,
            .upsert(existingID: "chat-1", body: "嘶感觉还是没有一种高级感呢 奇怪", at: t0.addingTimeInterval(4.0), finalized: true)
        )

        // Cancelled Pinyin stub ("buchu") cleared without Return is discarded, while real "ok" + Return is captured
        var pinyinDraft = TextDraftBuffer()
        pinyinDraft.reset(to: "")
        _ = pinyinDraft.observe(text: "buchu", now: t0, isComposing: false)
        XCTAssertEqual(pinyinDraft.observe(text: "", now: t0.addingTimeInterval(0.5), isComposing: false, sentTrigger: false), .none)

        _ = pinyinDraft.observe(text: "ok", now: t0.addingTimeInterval(2.0), isComposing: false)
        XCTAssertEqual(
            pinyinDraft.observe(text: "", now: t0.addingTimeInterval(2.2), isComposing: false, sentTrigger: true),
            .upsert(existingID: nil, body: "ok", at: t0.addingTimeInterval(2.0), finalized: true)
        )

        // Copy-paste continuity recognizes pasted continuation text
        var pasteDraft = TextDraftBuffer()
        pasteDraft.reset(to: "")
        _ = pasteDraft.observe(text: "你去帮我调查一下", now: t0, isComposing: false)
        XCTAssertTrue(pasteDraft.hasActiveContent)
        XCTAssertTrue(pasteDraft.isContinuation(of: "你去帮我调查一下MacStadium"))
    }

    func testTimelineStoryMergesAppSessionsAndInsertsIdleGaps() throws {
        let t0 = date("2026-11-10T14:00:00Z")
        let s1 = JournalEvent(id: "s1", kind: .activity, start: t0, end: t0.addingTimeInterval(180),
                              bundleID: "com.google.Chrome", appName: "Chrome", window: "GitHub")
        let s2 = JournalEvent(id: "s2", kind: .activity, start: t0.addingTimeInterval(185), end: t0.addingTimeInterval(360),
                              bundleID: "com.google.Chrome", appName: "Chrome", window: "SwiftUI Docs")
        let e1 = JournalEvent(id: "e1", kind: .edit, start: t0.addingTimeInterval(200),
                              bundleID: "com.google.Chrome", appName: "Chrome", window: "SwiftUI Docs",
                              body: "search query", sessionID: "s2")
        // 15 minute idle gap (14:06 -> 14:21)
        let s3 = JournalEvent(id: "s3", kind: .activity, start: t0.addingTimeInterval(1260), end: t0.addingTimeInterval(1800),
                              bundleID: "com.apple.dt.Xcode", appName: "Xcode", window: "DaySpool.xcodeproj")

        let blocks = TimelineStoryBuilder.build(
            from: [s1, s2, e1, s3],
            mergeGap: 60,
            idleThreshold: 180,
            newestFirst: false
        )
        XCTAssertEqual(blocks.count, 3)

        if case .activity(let chrome) = blocks[0] {
            XCTAssertEqual(chrome.appName, "Chrome")
            XCTAssertEqual(chrome.sessions.count, 2)
            XCTAssertEqual(chrome.windows.count, 2)
            XCTAssertEqual(chrome.edits.map(\.id), ["e1"])
            XCTAssertEqual(chrome.primaryTypedPreview, "search query")
        } else {
            XCTFail("Expected Chrome activity block first")
        }

        if case .idle(let gap) = blocks[1] {
            XCTAssertEqual(gap.duration, 900, accuracy: 0.1)
        } else {
            XCTFail("Expected 15m idle gap second")
        }

        if case .activity(let xcode) = blocks[2] {
            XCTAssertEqual(xcode.appName, "Xcode")
            XCTAssertEqual(xcode.primaryWindow, "DaySpool.xcodeproj")
        } else {
            XCTFail("Expected Xcode activity block third")
        }
    }

    func testStructuredOCRSeparatesHeaderSidebarMainAndFiltersNoise() {
        let obs: [ScreenTextReader.Observation] = [
            // Top window bar
            .init(text: "T3 Code", boundingBox: CGRect(x: 0.04, y: 0.94, width: 0.08, height: 0.025), confidence: 0.98),
            .init(text: "dayspool / main", boundingBox: CGRect(x: 0.30, y: 0.94, width: 0.16, height: 0.025), confidence: 0.96),
            // Low-confidence icon noise & lone arrow
            .init(text: "←", boundingBox: CGRect(x: 0.13, y: 0.94, width: 0.015, height: 0.02), confidence: 0.9),
            .init(text: "孕", boundingBox: CGRect(x: 0.02, y: 0.78, width: 0.015, height: 0.02), confidence: 0.42),
            .init(text: "品", boundingBox: CGRect(x: 0.02, y: 0.70, width: 0.015, height: 0.02), confidence: 0.45),
            // Left sidebar items (x in 0.04...0.20)
            .init(text: "Working", boundingBox: CGRect(x: 0.04, y: 0.82, width: 0.10, height: 0.025), confidence: 0.95),
            .init(text: "youtube运营", boundingBox: CGRect(x: 0.04, y: 0.78, width: 0.14, height: 0.025), confidence: 0.95),
            .init(text: "vupilo 主会话", boundingBox: CGRect(x: 0.04, y: 0.70, width: 0.14, height: 0.025), confidence: 0.95),
            .init(text: "dayspool", boundingBox: CGRect(x: 0.04, y: 0.62, width: 0.12, height: 0.025), confidence: 0.95),
            // Main pane (x in 0.28...0.90), including two boxes on the same visual line
            .init(text: "Structured OCR", boundingBox: CGRect(x: 0.28, y: 0.80, width: 0.20, height: 0.03), confidence: 0.99),
            .init(text: "Plan A", boundingBox: CGRect(x: 0.50, y: 0.802, width: 0.10, height: 0.03), confidence: 0.99),
            .init(text: "Separate header, sidebar, and main content cleanly.", boundingBox: CGRect(x: 0.28, y: 0.72, width: 0.58, height: 0.028), confidence: 0.98),
            .init(text: "Keep SQLite search backwards compatible.", boundingBox: CGRect(x: 0.28, y: 0.65, width: 0.52, height: 0.028), confidence: 0.97)
        ]

        let structured = ScreenTextReader.structure(obs)
        XCTAssertEqual(structured.header, ["T3 Code dayspool / main"])
        XCTAssertEqual(structured.sidebar, ["Working", "youtube运营", "vupilo 主会话", "dayspool"])
        XCTAssertEqual(structured.main, [
            "Structured OCR Plan A",
            "Separate header, sidebar, and main content cleanly.",
            "Keep SQLite search backwards compatible."
        ])
        XCTAssertTrue(structured.secondary.isEmpty)
        XCTAssertFalse(structured.searchableBody.contains("孕"))
        XCTAssertFalse(structured.searchableBody.contains("品"))
        XCTAssertTrue(structured.searchableBody.hasPrefix("Structured OCR Plan A"))
        XCTAssertTrue(structured.reportSummaryText.contains("Structured OCR Plan A"))
        XCTAssertFalse(structured.reportSummaryText.contains("youtube运营"))

        // Changing only sidebar unread badge does not change contentDedupeKey
        var badgeChanged = obs
        badgeChanged.append(.init(text: "3 unread", boundingBox: CGRect(x: 0.04, y: 0.54, width: 0.10, height: 0.025), confidence: 0.95))
        let second = ScreenTextReader.structure(badgeChanged)
        XCTAssertEqual(structured.contentDedupeKey, second.contentDedupeKey)
    }

    func testStructuredOCRPreservesSingleColumnDocumentWithoutFalseSidebar() {
        let obs: [ScreenTextReader.Observation] = [
            .init(text: "Swift Concurrency Guide", boundingBox: CGRect(x: 0.08, y: 0.82, width: 0.45, height: 0.04), confidence: 0.99),
            .init(text: "Actors isolate mutable state across concurrent tasks in Swift.", boundingBox: CGRect(x: 0.08, y: 0.72, width: 0.78, height: 0.03), confidence: 0.98),
            .init(text: "Use Sendable types when crossing isolation boundaries safely.", boundingBox: CGRect(x: 0.08, y: 0.64, width: 0.76, height: 0.03), confidence: 0.98),
            .init(text: "Avoid blocking the cooperative thread pool with synchronous I/O.", boundingBox: CGRect(x: 0.08, y: 0.56, width: 0.80, height: 0.03), confidence: 0.98)
        ]

        let structured = ScreenTextReader.structure(obs)
        XCTAssertTrue(structured.sidebar.isEmpty)
        XCTAssertEqual(structured.main.count, 4)
        XCTAssertEqual(structured.main.first, "Swift Concurrency Guide")
    }

    func testJournalStoreMigratesLegacyEventsTableAndRoundTripsStructuredOCR() throws {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("dayspool-legacy-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // Create a legacy 9-column events table (without `meta`) and seed one plain-text OCR row.
        var rawDB: OpaquePointer?
        XCTAssertEqual(sqlite3_open(tempURL.path, &rawDB), SQLITE_OK)
        let createSQL = """
            CREATE TABLE events (
                id TEXT PRIMARY KEY, kind TEXT NOT NULL, start REAL NOT NULL, end REAL NOT NULL,
                bundle TEXT NOT NULL, app TEXT NOT NULL, window TEXT NOT NULL, body TEXT NOT NULL,
                session TEXT REFERENCES events(id) ON DELETE CASCADE
            );
            INSERT INTO events VALUES ('legacy-ocr', 'ocr', 1700000000, 1700000000, 'com.test', 'TestApp', 'Win', 'Legacy plain text', NULL);
            """
        XCTAssertEqual(sqlite3_exec(rawDB, createSQL, nil, nil, nil), SQLITE_OK)
        sqlite3_close(rawDB)

        let store = try JournalStore(path: tempURL.path)
        let legacy = try XCTUnwrap(store.event(id: "legacy-ocr"))
        XCTAssertEqual(legacy.body, "Legacy plain text")
        XCTAssertNil(legacy.structuredOCR)

        let structured = StructuredOCR(header: ["Header"], sidebar: ["Thread 1"], main: ["Actual conversation line"])
        let now = Date(timeIntervalSince1970: 1700000100)
        let modern = JournalEvent(id: "modern-ocr", kind: .ocr, start: now, bundleID: "com.test",
                                  appName: "TestApp", window: "Win", body: structured.searchableBody,
                                  meta: structured.encodedJSON())
        try store.insert(modern)

        let loaded = try XCTUnwrap(store.event(id: "modern-ocr"))
        XCTAssertEqual(loaded.structuredOCR, structured)

        let period = ReportPeriod(kind: .hour, start: Date(timeIntervalSince1970: 1699999000),
                                  end: Date(timeIntervalSince1970: 1700001000))
        let evidence = try store.evidence(for: period)
        let evidenceModern = try XCTUnwrap(evidence.first(where: { $0.id == "modern-ocr" }))
        XCTAssertEqual(evidenceModern.structuredOCR, structured)
    }

    func testEvidencePrioritizesEditsAndPreservesBusyBurst() throws {
        let store = try JournalStore(path: ":memory:")
        let start = Date(timeIntervalSince1970: 3600)
        var burst: [JournalEvent] = []
        for i in 0..<8 {
            burst.append(JournalEvent(id: "e-\(i)", kind: .edit, start: start.addingTimeInterval(Double(i * 10)),
                                      bundleID: "com.tinyspeck.slackmacgap", appName: "Slack", body: "msg \(i)"))
            burst.append(JournalEvent(id: "a-\(i)", kind: .activity, start: start.addingTimeInterval(Double(i * 10)),
                                      end: start.addingTimeInterval(Double(i * 10 + 5)),
                                      bundleID: "com.tinyspeck.slackmacgap", appName: "Slack"))
        }
        try store.insertBatch(burst)
        let period = ReportPeriod(kind: .hour, start: start, end: start.addingTimeInterval(3600))
        let sampled = try store.evidence(for: period)
        let editIDs = sampled.filter { $0.kind == .edit }.map(\.id)
        XCTAssertEqual(editIDs.count, 8)
        XCTAssertEqual(sampled.first?.kind, .edit)
    }

    func testBrowserURLCleaningAddressFilterAndQuickCorrectionMerge() {
        // Strips scheme, www., query tokens, and fragments.
        XCTAssertEqual(
            AccessibilityReader.cleanBrowserURL("https://www.github.com/WillSuo-Github/dayspool/pull/12?token=secret#diff"),
            "github.com/WillSuo-Github/dayspool/pull/12"
        )
        XCTAssertEqual(AccessibilityReader.cleanBrowserURL("https://x.com/home/"), "x.com/home")
        XCTAssertNil(AccessibilityReader.cleanBrowserURL("chrome://whats-new/?auto=true"))
        XCTAssertNil(AccessibilityReader.cleanBrowserURL("file:///Users/test/a.html"))

        // Enriches generic browser titles without duplicating when already present.
        XCTAssertEqual(
            AccessibilityReader.enrichedWindowTitle(title: "Personal — Home / X", browserURL: "x.com/home"),
            "Personal — Home / X · x.com/home"
        )
        XCTAssertEqual(
            AccessibilityReader.enrichedWindowTitle(title: "github.com/WillSuo-Github/dayspool", browserURL: "github.com/WillSuo-Github/dayspool"),
            "github.com/WillSuo-Github/dayspool"
        )

        // Address bar auto-populated URLs are filtered, real search queries are kept.
        XCTAssertTrue(FocusSnapshot.looksLikeAutoFilledAddress("chrome://whats-new/?auto=true"))
        XCTAssertTrue(FocusSnapshot.looksLikeAutoFilledAddress("https://x.com"))
        XCTAssertTrue(FocusSnapshot.looksLikeAutoFilledAddress("drive.google.com/open?id=123&usp=chrome_ntp"))
        XCTAssertFalse(FocusSnapshot.looksLikeAutoFilledAddress("lumi"))
        XCTAssertFalse(FocusSnapshot.looksLikeAutoFilledAddress("swift accessibility electron"))

        // Quick typo retries merge while unrelated replies stay separate.
        XCTAssertTrue(CaptureCoordinator.isQuickCorrection(previous: "/boot", current: "/bo"))
        XCTAssertTrue(CaptureCoordinator.isQuickCorrection(previous: "/bo", current: "/boost"))
        XCTAssertTrue(CaptureCoordinator.isQuickCorrection(previous: "/boot", current: "/boost"))
        XCTAssertTrue(CaptureCoordinator.isQuickCorrection(previous: "luni", current: "lumi"))
        XCTAssertFalse(CaptureCoordinator.isQuickCorrection(previous: "需要", current: "好的"))
        XCTAssertFalse(CaptureCoordinator.isQuickCorrection(previous: "可以", current: "提交并推送吧"))

        // Slack unread markers and counters normalize cleanly so sessions & drafts never shatter.
        let slack = "com.tinyspeck.slackmacgap"
        XCTAssertEqual(
            AccessibilityReader.normalizeWindowTitle("! Sarah Du (DM) - TRON - 2 new items - Slack", bundleID: slack),
            "Sarah Du (DM) - TRON - Slack"
        )
        XCTAssertEqual(
            AccessibilityReader.normalizeWindowTitle("* team-bai - TRON - 1 new item - Slack", bundleID: slack),
            "team-bai - TRON - Slack"
        )
        XCTAssertEqual(
            AccessibilityReader.normalizeWindowTitle("(3) General - Discord", bundleID: "com.hnc.Discord"),
            "General - Discord"
        )
        // Non-chat apps preserve titles verbatim.
        XCTAssertEqual(
            AccessibilityReader.normalizeWindowTitle("* Unsaved Note", bundleID: "com.apple.TextEdit"),
            "* Unsaved Note"
        )

        // Terminal scrollback buffers are excluded from AXTextArea edit capture.
        XCTAssertTrue(AccessibilityReader.suppressesTextAreaEdits(bundleID: "com.googlecode.iterm2"))
        XCTAssertTrue(AccessibilityReader.suppressesTextAreaEdits(bundleID: "com.apple.Terminal"))
        XCTAssertTrue(AccessibilityReader.suppressesTextAreaEdits(bundleID: "com.mitchellh.ghostty"))
        XCTAssertFalse(AccessibilityReader.suppressesTextAreaEdits(bundleID: "com.t3tools.t3code"))
        XCTAssertFalse(AccessibilityReader.suppressesTextAreaEdits(bundleID: slack))
    }

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    private func date(_ iso: String) -> Date { ISO8601DateFormatter().date(from: iso)! }
}
