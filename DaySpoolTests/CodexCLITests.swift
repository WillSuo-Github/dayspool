import Foundation
import XCTest
@testable import DaySpool

final class CodexCLITests: XCTestCase {
    func testSyntheticJournalFlowsThroughCLIAndKeepsOnlyKnownEvidence() async throws {
        let fake = try fixture(script: """
            #!/bin/sh
            out=
            schema=
            while [ "$#" -gt 0 ]; do
              case "$1" in
                --output-last-message) out="$2"; shift ;;
                --output-schema) schema="$2"; shift ;;
              esac
              shift
            done
            [ -f "$schema" ] || exit 41
            prompt="$(cat)"
            case "$prompt" in *"Created a synthetic test note"*) ;; *) exit 42 ;; esac
            case "$prompt" in *"fixture-id"*) ;; *) exit 43 ;; esac
            case "$prompt" in *"before-opt-in"*|*"not-a-real-secret"*) exit 44 ;; esac
            printf '%s' '{"items":[{"project":"Test","update":"Created a synthetic note","status":"observed","evidenceIDs":["fixture-id","not-a-source"]}]}' > "$out"
            """)
        defer { try? FileManager.default.removeItem(at: fake.deletingLastPathComponent()) }
        try await runSyntheticJournal(using: fake)
    }

    @MainActor
    private func runSyntheticJournal(using executable: URL) async throws {
        let store = try JournalStore(path: ":memory:")
        let time = Date(timeIntervalSince1970: 360)
        let event = JournalEvent(id: "fixture-id", kind: .edit, start: time, bundleID: "test.fixture",
                                 appName: "Fixture", body: "Created a synthetic test note\napi_key=not-a-real-secret")
        let old = JournalEvent(kind: .edit, start: time.addingTimeInterval(-60), bundleID: "test.fixture",
                               appName: "Fixture", body: "before-opt-in")
        try store.insert(old)
        try store.insert(event)
        let result = try await ReportGenerator(store: store, client: .init(executable: executable))
            .generate(period: .init(kind: .hour, start: Date(timeIntervalSince1970: 0),
                                    end: Date(timeIntervalSince1970: 3600)), language: "English", after: time)
        XCTAssertEqual(result.items.map(\.evidenceIDs), [["fixture-id"]])
    }

    func testUnresponsiveCLIIsInterrupted() async throws {
        let fake = try fixture(script: "#!/bin/sh\nexec /bin/sleep 30\n")
        defer { try? FileManager.default.removeItem(at: fake.deletingLastPathComponent()) }
        let client = CodexCLI(executable: fake, timeout: .milliseconds(200))
        let start = ContinuousClock.now
        do {
            _ = try await client.summarize(kind: .hour, input: [], language: "English")
            XCTFail("Expected a timeout")
        } catch CodexCLI.Failure.timedOut {
            XCTAssertLessThan(start.duration(to: .now), .seconds(5))
        }
    }

    @MainActor
    func testUnifiedFileActivitySendsOnlyNewNames() async throws {
        let fake = try fixture(script: """
            #!/bin/sh
            while [ "$#" -gt 0 ]; do
              case "$1" in --output-last-message) out="$2"; shift ;; esac
              shift
            done
            prompt="$(cat)"
            case "$prompt" in *"new-budget.pdf"*) ;; *) exit 51 ;; esac
            case "$prompt" in *"prior-file.pdf"*|*"/private-demo"*) exit 52 ;; esac
            printf '%s' '{"items":[{"project":"Fixture","update":"Observed a file modification","status":"observed","evidenceIDs":["file-new"]}]}' > "$out"
            """)
        defer { try? FileManager.default.removeItem(at: fake.deletingLastPathComponent()) }
        let store = try JournalStore(path: ":memory:")
        let since = Date(timeIntervalSince1970: 600)
        let prior = FileChange(action: .modified, path: "/private-demo/prior-file.pdf",
                               firstSeen: since.addingTimeInterval(-10), lastSeen: since, notifications: 1)
        let new = FileChange(action: .modified, path: "/private-demo/new-budget.pdf",
                             firstSeen: since, lastSeen: since, notifications: 1).journalEvent
        try store.insertBatch([prior.journalEvent, .init(id: "file-new", kind: new.kind, start: new.start,
                                                        end: new.end, bundleID: new.bundleID, appName: new.appName,
                                                        window: new.window, body: new.body)])
        let period = ReportPeriod(kind: .hour, start: Date(timeIntervalSince1970: 0),
                                  end: Date(timeIntervalSince1970: 3600))
        let result = try await ReportGenerator(store: store, client: .init(executable: fake))
            .generate(period: period, language: "English", filesSince: since)
        XCTAssertEqual(result.items.first?.evidenceIDs, ["file-new"])
        XCTAssertEqual(result.fileActivitySince, since)
    }

    @MainActor
    func testClaudeCLIStructuredEnvelopeAndRichReportFields() async throws {
        let fake = try fixture(script: """
            #!/bin/sh
            saw_print=0
            saw_schema=0
            while [ "$#" -gt 0 ]; do
              case "$1" in
                --print) saw_print=1 ;;
                --json-schema) saw_schema=1; shift ;;
              esac
              shift
            done
            [ "$saw_print" = "1" ] || exit 61
            [ "$saw_schema" = "1" ] || exit 62
            prompt="$(cat)"
            case "$prompt" in *"Total active time:"*) ;; *) exit 63 ;; esac
            printf '%s' '{"type":"result","structured_output":{"headline":"Shipped DaySpool rich reports","overview":"Focused on multi-provider reports and daily summaries.","items":[{"project":"DaySpool","update":"Added Claude CLI and rich daily summaries with executive overview.","details":["Implemented multi-provider client","Added time snapshot bar"],"timeHint":"14:00–14:30","status":"completed","evidenceIDs":["act-1","edit-1"]}],"nextSteps":["Test Gemini provider"]}}'
            """)
        defer { try? FileManager.default.removeItem(at: fake.deletingLastPathComponent()) }
        let store = try JournalStore(path: ":memory:")
        let start = Date(timeIntervalSince1970: 3600)
        let act = JournalEvent(id: "act-1", kind: .activity, start: start, end: start.addingTimeInterval(1800),
                               bundleID: "com.apple.dt.Xcode", appName: "Xcode", window: "DaySpool")
        let edit = JournalEvent(id: "edit-1", kind: .edit, start: start.addingTimeInterval(300),
                                bundleID: "com.apple.dt.Xcode", appName: "Xcode", window: "DaySpool",
                                body: "Implemented ReportProvider", sessionID: "act-1")
        try store.insertBatch([act, edit])
        let dayPeriod = ReportPeriod(kind: .day, start: Date(timeIntervalSince1970: 0),
                                     end: Date(timeIntervalSince1970: 86_400), isManual: true)
        let client = ClaudeCLI(executable: fake, model: "sonnet")
        let report = try await ReportGenerator(store: store, client: client)
            .generate(period: dayPeriod, language: "English")

        XCTAssertEqual(report.headline, "Shipped DaySpool rich reports")
        XCTAssertEqual(report.overview, "Focused on multi-provider reports and daily summaries.")
        XCTAssertEqual(report.items.count, 1)
        XCTAssertEqual(report.items.first?.details, ["Implemented multi-provider client", "Added time snapshot bar"])
        XCTAssertEqual(report.items.first?.timeHint, "14:00–14:30")
        XCTAssertEqual(report.nextSteps, ["Test Gemini provider"])
        XCTAssertEqual(report.providerLabel, "Claude CLI · sonnet")
        XCTAssertEqual(report.timeSnapshot?.activeSeconds ?? 0, 1800, accuracy: 0.1)
        XCTAssertEqual(report.timeSnapshot?.topApps.first?.appName, "Xcode")
    }

    @MainActor
    func testAgyCLIStructuredEnvelopeAndSchemaFlag() async throws {
        let fake = try fixture(script: """
            #!/bin/sh
            saw_schema=0
            saw_print=0
            saw_sandbox=0
            while [ "$#" -gt 0 ]; do
              case "$1" in
                --json-schema) [ -f "$2" ] && saw_schema=1; shift ;;
                --sandbox) saw_sandbox=1 ;;
                --print=*) saw_print=1 ;;
              esac
              shift
            done
            [ "$saw_schema" = "1" ] || exit 71
            [ "$saw_sandbox" = "1" ] || exit 72
            [ "$saw_print" = "1" ] || exit 73
            printf '%s' '{"conversation_id":"test","status":"SUCCESS","response":"{}","structured_output":{"headline":"Agy summary","overview":"Verified agy CLI report generation.","items":[{"project":"DaySpool","update":"Connected agy CLI provider cleanly.","details":["Enforced JSON schema","Used sandbox plan mode"],"timeHint":"15:40","status":"completed","evidenceIDs":["agy-e1"]}],"nextSteps":[]}}'
            """)
        defer { try? FileManager.default.removeItem(at: fake.deletingLastPathComponent()) }
        let store = try JournalStore(path: ":memory:")
        let start = Date(timeIntervalSince1970: 3600)
        try store.insert(JournalEvent(id: "agy-e1", kind: .edit, start: start, bundleID: "com.t3tools.t3code",
                                      appName: "T3 Code", body: "Added agy CLI support"))
        let period = ReportPeriod(kind: .hour, start: Date(timeIntervalSince1970: 3000),
                                  end: Date(timeIntervalSince1970: 6600), isManual: true)
        let result = try await ReportGenerator(store: store, client: AgyCLI(executable: fake))
            .generate(period: period, language: "Simplified Chinese")
        XCTAssertEqual(result.headline, "Agy summary")
        XCTAssertEqual(result.providerLabel, "agy CLI")
        XCTAssertEqual(result.items.first?.evidenceIDs, ["agy-e1"])
        XCTAssertEqual(result.items.first?.details, ["Enforced JSON schema", "Used sandbox plan mode"])
    }

    func testReportJSONDecodingAndProviderFactoryValidation() throws {
        // Markdown-fenced JSON from HTTP LLM providers
        let fenced = """
        ```json
        {"headline":"Morning work","overview":"Built features.","items":[{"project":"App","update":"Did work","details":["Step 1"],"timeHint":"09:00","status":"inProgress","evidenceIDs":["e1"]}],"nextSteps":["Ship"]}
        ```
        """
        let decoded = try XCTUnwrap(ReportPromptBuilder.decodeReportJSON(from: fenced))
        XCTAssertEqual(decoded.headline, "Morning work")
        XCTAssertEqual(decoded.items.first?.details, ["Step 1"])

        // Legacy ReportContent JSON without new optional fields still decodes cleanly
        let legacy = #"{"items":[{"project":"Old","update":"Legacy item","status":"observed","evidenceIDs":["e1"]}]}"#
        let legacyDecoded = try XCTUnwrap(ReportPromptBuilder.decodeReportJSON(from: legacy))
        XCTAssertNil(legacyDecoded.headline)
        XCTAssertEqual(legacyDecoded.items.first?.project, "Old")

        // OpenAI-compatible URL normalization & local Ollama without API key
        XCTAssertEqual(
            OpenAICompatibleClient.chatCompletionsURL(from: URL(string: "https://api.deepseek.com")!).absoluteString,
            "https://api.deepseek.com/v1/chat/completions"
        )
        XCTAssertEqual(
            OpenAICompatibleClient.chatCompletionsURL(from: URL(string: "https://api.openai.com/v1")!).absoluteString,
            "https://api.openai.com/v1/chat/completions"
        )
        let localConfig = ReportProviderConfig(kind: .openAICompatible, executablePath: "",
                                               baseURL: "http://127.0.0.1:11434/v1", model: "qwen2.5", apiKey: "")
        XCTAssertNoThrow(try ReportProviderFactory.makeClient(from: localConfig))

        let remoteNoKey = ReportProviderConfig(kind: .openAICompatible, executablePath: "",
                                               baseURL: "https://api.openai.com/v1", model: "gpt-4.1-mini", apiKey: "")
        XCTAssertThrowsError(try ReportProviderFactory.makeClient(from: remoteNoKey))
    }

    @MainActor
    func testBudgetOverflowMarksBudgetStatsTruncated() async throws {
        let fake = try fixture(script: """
            #!/bin/sh
            while [ "$#" -gt 0 ]; do
              case "$1" in --output-last-message) out="$2"; shift ;; esac
              shift
            done
            cat > /dev/null
            printf '%s' '{"headline":"Partial day","overview":"Trimmed test.","items":[{"project":"DaySpool","update":"Recorded partial evidence.","status":"inProgress","evidenceIDs":["e3"]}]}' > "$out"
            """)
        defer { try? FileManager.default.removeItem(at: fake.deletingLastPathComponent()) }
        let store = try JournalStore(path: ":memory:")
        let start = Date(timeIntervalSince1970: 3600)
        let longText = String(repeating: "Detailed engineering notes on report budget behavior. ", count: 5)
        try store.insertBatch([
            JournalEvent(id: "e1", kind: .edit, start: start, bundleID: "com.apple.dt.Xcode",
                         appName: "Xcode", window: "DaySpool", body: longText),
            JournalEvent(id: "e2", kind: .edit, start: start.addingTimeInterval(60), bundleID: "com.apple.dt.Xcode",
                         appName: "Xcode", window: "DaySpool", body: longText),
            JournalEvent(id: "e3", kind: .edit, start: start.addingTimeInterval(120), bundleID: "com.apple.dt.Xcode",
                         appName: "Xcode", window: "DaySpool", body: longText)
        ])
        let period = ReportPeriod(kind: .day, start: Date(timeIntervalSince1970: 0),
                                  end: Date(timeIntervalSince1970: 86_400), isManual: true)
        let result = try await ReportGenerator(store: store, client: .init(executable: fake), budgetBytes: 420)
            .generate(period: period, language: "English")
        let stats = try XCTUnwrap(result.budgetStats)
        XCTAssertTrue(stats.wasTruncated)
        XCTAssertEqual(stats.budgetBytes, 420)
        XCTAssertEqual(stats.includedCount, 1)
        XCTAssertEqual(stats.omittedCount, 2)
        XCTAssertGreaterThan(stats.totalCandidateBytes, stats.budgetBytes)
        let md = result.markdown(for: period)
        XCTAssertTrue(md.contains("[!WARNING]"))
    }

    func testDeduplicateOverlappingOCRSupersedesNearDuplicates() {
        let t0 = Date(timeIntervalSince1970: 1000)
        let earlier = JournalEvent(
            id: "ocr-1", kind: .ocr, start: t0, bundleID: "com.t3tools.t3code",
            appName: "T3 Code", window: "DaySpool",
            body: "Building the 500KB report budget\nUpdating JournalStore evidence query\nAdding UI truncation warning banner\nRunning unit tests now"
        )
        let later = JournalEvent(
            id: "ocr-2", kind: .ocr, start: t0.addingTimeInterval(20), bundleID: "com.t3tools.t3code",
            appName: "T3 Code", window: "DaySpool",
            body: "Building the 500KB report budget\nUpdating JournalStore evidence query\nAdding UI truncation warning banner\nRunning unit tests now\nAll 42 tests passed!"
        )
        let otherWindow = JournalEvent(
            id: "ocr-3", kind: .ocr, start: t0.addingTimeInterval(40), bundleID: "com.google.Chrome",
            appName: "Chrome", window: "GitHub PR #12",
            body: "Merged pull request #12\nRelease v1.2.0 tagged and deployed"
        )
        let (kept, removed) = ReportGenerator.deduplicateOverlappingOCR([earlier, later, otherWindow])
        XCTAssertEqual(removed, 1)
        XCTAssertEqual(kept.map(\.id), ["ocr-2", "ocr-3"])
    }

    private func fixture(script: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        let path = directory.appendingPathComponent("codex")
        try Data(script.utf8).write(to: path)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: path.path)
        return path
    }
}
