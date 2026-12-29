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

    func testAttributionNormalizationAndLegacyScopeCompatibility() throws {
        // Contradictory (actor, responsibility, status) pairs are normalized in ReportGenerator.validate
        let raw = ReportContent(items: [
            .init(project: "Vupilo", update: "Delegated review to Agent", status: .completed,
                  evidenceIDs: ["e1"], actor: .user, responsibility: .personalDelegated, category: .other),
            .init(project: "SuperApp", update: "Decided pricing model", status: .observed,
                  evidenceIDs: ["e2"], actor: .agent, responsibility: .personalDecision, category: .other),
            .init(project: "Docs", update: "Delegated follow-up to teammate", status: .inProgress,
                  evidenceIDs: ["e3"], actor: .teammate, responsibility: .personalDelegated, category: .work),
            .init(project: "News", update: "Read industry article", status: .observed,
                  evidenceIDs: ["e4"], actor: .unknown, responsibility: .observed, category: .other)
        ])
        let rules = ProjectCategoryRules(
            workKeywords: ["Docs"],
            personalKeywords: ["Vupilo", "SuperApp"]
        )
        let validated = try ReportGenerator.validate(raw, allowed: ["e1", "e2", "e3", "e4"], categoryRules: rules)
        XCTAssertEqual(validated.items.count, 4)

        XCTAssertEqual(validated.items[0].actor, .agent)
        XCTAssertEqual(validated.items[0].responsibility, .personalDelegated)
        XCTAssertEqual(validated.items[0].category, .personal)
        XCTAssertEqual(validated.items[0].attributionLabel, "Delegated · Agent")

        XCTAssertEqual(validated.items[1].actor, .user)
        XCTAssertEqual(validated.items[1].responsibility, .personalDecision)
        XCTAssertEqual(validated.items[1].status, .inProgress)
        XCTAssertEqual(validated.items[1].category, .personal)
        XCTAssertEqual(validated.items[1].attributionLabel, "Decision · You")

        XCTAssertEqual(validated.items[2].actor, .teammate)
        XCTAssertEqual(validated.items[2].category, .work)
        XCTAssertEqual(validated.items[2].attributionLabel, "Delegated · Teammate")

        XCTAssertEqual(validated.items[3].actor, .unknown)
        XCTAssertEqual(validated.items[3].responsibility, .observed)
        XCTAssertEqual(validated.items[3].status, .observed)

        // Legacy scope JSON still decodes cleanly, while newly encoded JSON omits legacy scope
        let legacyJSON = #"{"items":[{"project":"Legacy","update":"Owned task","status":"completed","scope":"owned","evidenceIDs":["e1"]}]}"#
        let legacyDecoded = try XCTUnwrap(ReportPromptBuilder.decodeReportJSON(from: legacyJSON))
        XCTAssertEqual(legacyDecoded.items.first?.responsibility, .personalDirect)
        XCTAssertEqual(legacyDecoded.items.first?.category, .other)

        let encoded = String(decoding: try JSONEncoder().encode(validated), as: UTF8.self)
        XCTAssertFalse(encoded.contains("\"scope\""))
        XCTAssertTrue(encoded.contains("\"category\""))

        // JSON schema requires actor, responsibility, category and drops legacy scope
        let itemProps = (ReportPromptBuilder.jsonSchema["properties"] as? [String: Any])?["items"] as? [String: Any]
        let itemDef = itemProps?["items"] as? [String: Any]
        let required = Set(itemDef?["required"] as? [String] ?? [])
        XCTAssertFalse(required.contains("scope"))
        XCTAssertTrue(required.contains("actor"))
        XCTAssertTrue(required.contains("responsibility"))
        XCTAssertTrue(required.contains("category"))
    }

    func testCategoryRulesAndFilteredMarkdownExport() {
        let rules = ProjectCategoryRules(
            workKeywords: ProjectCategoryRules.parse("CompanyApp，Neo；data-report"),
            personalKeywords: ProjectCategoryRules.parse("Vupilo, DaySpool\nYouTube")
        )
        XCTAssertEqual(rules.classify(project: "CompanyApp Release"), .work)
        XCTAssertEqual(rules.classify(project: "Vupilo Player"), .personal)
        XCTAssertEqual(rules.classify(project: "Unlisted", update: "Updated data-report queries"), .work)
        XCTAssertEqual(rules.classify(project: "Misc", fallback: .personal), .personal)

        let report = ReportContent(
            items: [
                .init(project: "CompanyApp", update: "Shipped release", status: .completed,
                      evidenceIDs: ["e1"], actor: .agent, responsibility: .personalDelegated, category: .other,
                      details: ["Verified installer"], timeHint: "10:00–12:00"),
                .init(project: "DaySpool", update: "Improved UI badges", status: .completed,
                      evidenceIDs: ["e2"], actor: .user, responsibility: .personalDirect, category: .other),
                .init(project: "Industry News", update: "Browsed release notes", status: .observed,
                      evidenceIDs: ["e3"], actor: .unknown, responsibility: .observed, category: .other,
                      details: ["Checked changelog"])
            ],
            headline: "Mixed day",
            overview: "Both work and personal progress.",
            nextSteps: ["Follow up tomorrow"]
        )
        let period = ReportPeriod(kind: .day, start: Date(timeIntervalSince1970: 0),
                                  end: Date(timeIntervalSince1970: 86_400))

        let allMD = report.markdown(for: period, filter: .all, categoryRules: rules)
        XCTAssertTrue(allMD.contains("[Work] [Delegated · Agent]"))
        XCTAssertTrue(allMD.contains("[Personal] [Direct · You]"))
        XCTAssertTrue(allMD.contains("## Background & Observed"))
        XCTAssertTrue(allMD.contains("Checked changelog"))
        XCTAssertTrue(allMD.contains("_Evidence: e3_"))

        let workMD = report.markdown(for: period, filter: .work, categoryRules: rules)
        XCTAssertTrue(workMD.contains("Daily Report · Work"))
        XCTAssertTrue(workMD.contains("CompanyApp"))
        XCTAssertFalse(workMD.contains("DaySpool"))
        XCTAssertFalse(workMD.contains("Industry News"))
    }

    @MainActor
    func testWeeklyAggregationForwardsStatusCategoryAndTimeHint() async throws {
        let fake = try fixture(script: """
            #!/bin/sh
            while [ "$#" -gt 0 ]; do
              case "$1" in --output-last-message) out="$2"; shift ;; esac
              shift
            done
            prompt="$(cat)"
            case "$prompt" in *"status=completed"*) ;; *) exit 81 ;; esac
            case "$prompt" in *"category=work"*) ;; *) exit 82 ;; esac
            case "$prompt" in *"14:00–15:30"*) ;; *) exit 83 ;; esac
            case "$prompt" in *"Work / company projects"*) ;; *) exit 84 ;; esac
            printf '%s' '{"headline":"Weekly recap","overview":"Shipped work item.","items":[{"project":"CompanyApp","update":"Completed weekly work.","details":["Merged PR"],"timeHint":"Mon","status":"completed","actor":"agent","responsibility":"personalDelegated","category":"work","evidenceIDs":["d1"]}],"nextSteps":[]}' > "$out"
            """)
        defer { try? FileManager.default.removeItem(at: fake.deletingLastPathComponent()) }
        let store = try JournalStore(path: ":memory:")
        let dayStart = Date(timeIntervalSince1970: 86_400)
        let dayPeriod = ReportPeriod(kind: .day, start: dayStart, end: dayStart.addingTimeInterval(86_400))
        let dayContent = ReportContent(items: [
            .init(project: "CompanyApp", update: "Shipped release", status: .completed,
                  evidenceIDs: ["d1"], actor: .agent, responsibility: .personalDelegated, category: .other,
                  details: ["Merged PR"], timeHint: "14:00–15:30")
        ])
        try store.enqueue(dayPeriod)
        try store.save(dayContent, for: dayPeriod)

        let weekPeriod = ReportPeriod(kind: .week, start: dayStart, end: dayStart.addingTimeInterval(7 * 86_400))
        let rules = ProjectCategoryRules(workKeywords: ["CompanyApp"], personalKeywords: ["DaySpool"])
        let result = try await ReportGenerator(store: store, client: .init(executable: fake), categoryRules: rules)
            .generate(period: weekPeriod, language: "English")
        XCTAssertEqual(result.items.first?.category, .work)
        XCTAssertEqual(result.items.first?.actor, .agent)
    }

    func testTimeBreakdownEngineClarificationsAndAssistantActions() throws {
        let base = Date(timeIntervalSince1970: 1_766_000_000)
        let interval = DateInterval(start: base, duration: 14 * 86_400)

        var config = TimeAuditConfig.defaultConfig()
        config.upsertRule(ClassificationRule(tagID: "work", matchType: .windowContains, pattern: "revision"))
        config.upsertRule(ClassificationRule(tagID: "side-product", matchType: .windowContains, pattern: "Vupilo"))

        let samples: [ActivitySample] = [
            ActivitySample(start: base, end: base.addingTimeInterval(3600),
                           bundleID: "com.t3tools.t3code", appName: "T3 Code", window: "revision / migrate service"),
            ActivitySample(start: base.addingTimeInterval(3600), end: base.addingTimeInterval(5400),
                           bundleID: "com.t3tools.t3code", appName: "T3 Code", window: "Vupilo / player polish"),
            // Unclassified 30m project -> should surface in Clarifications Inbox
            ActivitySample(start: base.addingTimeInterval(5400), end: base.addingTimeInterval(7200),
                           bundleID: "com.t3tools.t3code", appName: "T3 Code", window: "myyt / youtube 运营"),
            // Unclassified 25m black-box WeChat -> should surface as black-box card
            ActivitySample(start: base.addingTimeInterval(13 * 86_400), end: base.addingTimeInterval(13 * 86_400 + 1500),
                           bundleID: "com.tencent.xinWeChat", appName: "WeChat", window: "Weixin")
        ]

        let breakdown = TimeBreakdownEngine.compute(samples: samples, in: interval, config: config)
        XCTAssertEqual(breakdown.totalSeconds, 8700, accuracy: 0.1)
        XCTAssertEqual(breakdown.classifiedSeconds, 5400, accuracy: 0.1)
        XCTAssertEqual(breakdown.unclassifiedSeconds, 3300, accuracy: 0.1)
        XCTAssertEqual(breakdown.blackBoxSeconds, 1500, accuracy: 0.1)

        let clarifications = ClarificationDetector.detect(samples: samples, in: interval, config: config)
        XCTAssertEqual(clarifications.count, 2)
        XCTAssertTrue(clarifications.contains { $0.kind == .unclassifiedProject && $0.suggestedPattern == "myyt" })
        XCTAssertTrue(clarifications.contains { $0.kind == .blackBoxSession && $0.bundleID == "com.tencent.xinWeChat" })

        // Apply Assistant actions: add rule for myyt, rename tag, add memory, add black-box time override
        let iso = ISO8601DateFormatter()
        let actions: [AssistantAction] = [
            AssistantAction(type: .addRule, tagID: "side-growth", matchType: "windowContains", pattern: "myyt"),
            AssistantAction(type: .renameTag, tagID: "work", tagName: "主业"),
            AssistantAction(type: .addMemory, text: "Windows Neo release verification is delegated"),
            AssistantAction(type: .addTimeOverride, tagID: "life", note: "Family chat",
                            startISO: iso.string(from: base.addingTimeInterval(13 * 86_400)),
                            endISO: iso.string(from: base.addingTimeInterval(13 * 86_400 + 1500)),
                            bundleID: "com.tencent.xinWeChat")
        ]
        let applied = AssistantService.applyActions(actions, to: &config)
        XCTAssertEqual(applied.count, 4)
        XCTAssertEqual(config.tag(forID: "work")?.name, "主业")
        XCTAssertEqual(config.memories.count, 1)

        // After applying rules & override, 100% of samples are classified and inbox is clear
        let afterBreakdown = TimeBreakdownEngine.compute(samples: samples, in: interval, config: config)
        XCTAssertEqual(afterBreakdown.classifiedPercentage, 100)
        XCTAssertEqual(ClarificationDetector.detect(samples: samples, in: interval, config: config).count, 0)

        // Browser titles containing " / " still extract host domain (e.g. "Personal — Home / X · x.com/home" -> "x.com")
        let safariSubject = ActivitySubjectExtractor.extract(
            bundleID: "com.apple.Safari",
            appName: "Safari",
            window: "Personal — Home / X · x.com/home"
        )
        XCTAssertEqual(safariSubject.displayName, "x.com")
        XCTAssertEqual(safariSubject.suggestedPattern, "x.com")

        // App name matches default windowContains rule when window title is a media URL/filename
        let vupiloSample = ActivitySample(
            start: base, end: base.addingTimeInterval(600),
            bundleID: "com.willsuo.vupilo", appName: "Vupilo", window: "al.flv.huya.com"
        )
        XCTAssertEqual(config.classify(sample: vupiloSample)?.id, "side-product")

        // Multi-purpose container apps without a project/domain title stay black-box (never prompt an app-wide rule)
        let bareT3 = ActivitySubjectExtractor.extract(
            bundleID: "com.t3tools.t3code", appName: "T3 Code (Nightly)", window: "T3 Code (Nightly)"
        )
        XCTAssertTrue(bareT3.isBlackBox)

        let safariNoURL = ActivitySubjectExtractor.extract(
            bundleID: "com.apple.Safari", appName: "Safari", window: "Personal — Start Page"
        )
        XCTAssertTrue(safariNoURL.isBlackBox)

        let safariOldX = ActivitySubjectExtractor.extract(
            bundleID: "com.apple.Safari", appName: "Safari", window: "Personal — Home / X"
        )
        XCTAssertFalse(safariOldX.isBlackBox)
        XCTAssertEqual(safariOldX.displayName, "X (Twitter)")
    }

    func testTitleAndURLEnrichmentPreservesURLAndExtractsDocumentAndOCRHints() throws {
        // Long browser page titles must NEVER truncate the appended URL off the end
        let longTweet = "Personal — " + String(repeating: "SwiftUI native desktop performance discussion ", count: 7)
        let enriched = AccessibilityReader.enrichedWindowTitle(title: longTweet, browserURL: "x.com/ugur/status/123", maxLength: 240)
        XCTAssertLessThanOrEqual(enriched.count, 240)
        XCTAssertTrue(enriched.hasSuffix(" · x.com/ugur/status/123"))

        // Scheme-less Chrome/Safari address bar URLs normalize cleanly while blocking internal schemes/searches
        XCTAssertEqual(AccessibilityReader.cleanBrowserURL("x.com/home?tab=following"), "x.com/home")
        XCTAssertEqual(AccessibilityReader.cleanBrowserURL("www.seller.goofish.com/item/123/"), "seller.goofish.com/item/123")
        XCTAssertNil(AccessibilityReader.cleanBrowserURL("chrome://extensions"))
        XCTAssertNil(AccessibilityReader.cleanBrowserURL("how to fix swift"))

        // Finder / Preview / Editor file:// AXDocument labels decode cleanly
        XCTAssertEqual(AccessibilityReader.cleanDocumentLabel("file:///Users/\(NSUserName())/Downloads"), "Downloads")
        XCTAssertEqual(AccessibilityReader.cleanDocumentLabel("file:///Users/\(NSUserName())/Github/dayspool/Report.swift"), "dayspool / Report.swift")

        // Structured OCR title fallback recovers project context for bare-title Electron views
        let ocr = StructuredOCR(header: [], sidebar: ["Working"], main: ["What should we build in Bittorrent-macos?", "Describe your task"], secondary: [])
        XCTAssertEqual(ScreenTextReader.extractTitleHint(from: ocr, appName: "T3 Code (Nightly)"), "Bittorrent-macos / New thread")

        // Historical bare-title sessions in SQLite inherit child OCR/edit context for accurate classification
        let store = try JournalStore(path: ":memory:")
        let t0 = Date(timeIntervalSince1970: 1_766_200_000)
        try store.insert(JournalEvent(id: "bare-t3", kind: .activity, start: t0, end: t0.addingTimeInterval(180),
                                      bundleID: "com.t3tools.t3code", appName: "T3 Code (Nightly)", window: "T3 Code (Nightly)"))
        try store.insert(JournalEvent(id: "bare-ocr", kind: .ocr, start: t0.addingTimeInterval(5), end: t0.addingTimeInterval(5),
                                      bundleID: "com.t3tools.t3code", appName: "T3 Code (Nightly)", window: "T3 Code (Nightly)",
                                      body: "Runs on aws-mac\nName\nsentry任务巡查和修复", sessionID: "bare-t3"))
        let samples = try store.activitySamples(in: DateInterval(start: t0.addingTimeInterval(-60), duration: 600))
        XCTAssertEqual(samples.count, 1)
        XCTAssertTrue(samples[0].contextHint?.contains("aws-mac") == true)

        var cfg = TimeAuditConfig.defaultConfig()
        cfg.upsertRule(ClassificationRule(tagID: "work", matchType: .windowContains, pattern: "aws-mac"))
        XCTAssertEqual(cfg.classify(sample: samples[0])?.id, "work")
    }

    @MainActor
    func testWeeklyTimeSnapshotDoesNotTruncatePast4000ActivityRows() async throws {
        let store = try JournalStore(path: ":memory:")
        let start = Date(timeIntervalSince1970: 1_766_000_000)
        // Insert 4,200 short activity rows (each 10s -> total 42,000s)
        var batch: [JournalEvent] = []
        batch.reserveCapacity(4200)
        for i in 0..<4200 {
            let s = start.addingTimeInterval(Double(i * 15))
            batch.append(JournalEvent(
                id: "act-\(i)",
                kind: .activity,
                start: s,
                end: s.addingTimeInterval(10),
                bundleID: "com.t3tools.t3code",
                appName: "T3 Code",
                window: "Vupilo / session"
            ))
        }
        try store.insertBatch(batch)
        let interval = DateInterval(start: start, duration: 7 * 86_400)
        let loaded = try store.activitySamples(in: interval)
        XCTAssertEqual(loaded.count, 4200)

        var config = TimeAuditConfig.defaultConfig()
        config.upsertRule(ClassificationRule(tagID: "side-product", matchType: .windowContains, pattern: "Vupilo"))
        let breakdown = TimeBreakdownEngine.compute(samples: loaded, in: interval, config: config)
        XCTAssertEqual(breakdown.totalSeconds, 42_000, accuracy: 0.1)
        XCTAssertEqual(breakdown.tagSlices.first?.tagID, "side-product")
        XCTAssertEqual(breakdown.tagSlices.first?.seconds ?? 0, 42_000, accuracy: 0.1)
    }

    func testSinglePassTimeAuditAnalyzerParityAndLargeScalePerformance() throws {
        let now = Date(timeIntervalSince1970: 1_767_000_000)
        let interval14d = DateInterval(start: now.addingTimeInterval(-14 * 86_400), end: now)
        let interval7d = DateInterval(start: now.addingTimeInterval(-7 * 86_400), end: now)
        let dayInterval = DateInterval(start: now.addingTimeInterval(-86_400), end: now)

        var config = TimeAuditConfig.defaultConfig()
        for idx in 0..<48 {
            let tagID = idx % 2 == 0 ? "work" : "side-product"
            config.upsertRule(ClassificationRule(
                tagID: tagID,
                matchType: .windowContains,
                pattern: "project-\(idx)"
            ))
        }
        config.upsertRule(ClassificationRule(tagID: "life", matchType: .bundleEquals, pattern: "com.apple.mail"))
        config.upsertRule(ClassificationRule(tagID: "learning", matchType: .windowRegex, pattern: #"RFC-\d{4}"#))
        config.upsertRule(ClassificationRule(tagID: "side-growth", matchType: .projectContains, pattern: "x.com"))
        config.addOverride(TimeBlockOverride(
            start: now.addingTimeInterval(-3600),
            end: now.addingTimeInterval(-1800),
            bundleID: "com.tencent.xinWeChat",
            tagID: "life"
        ))
        let legacy = ProjectCategoryRules(workKeywords: ["legacy-corp"], personalKeywords: ["legacy-hobby"])

        // 22,000 samples across ~220 distinct titles to mirror real 14-day multi-device databases.
        var samples: [ActivitySample] = []
        samples.reserveCapacity(22_000)
        for i in 0..<22_000 {
            let offset = Double(i) * (14.0 * 86_400.0 / 22_000.0)
            let start = interval14d.start.addingTimeInterval(offset)
            let end = start.addingTimeInterval(25)
            let bucket = i % 220
            let sample: ActivitySample
            if bucket < 48 {
                sample = ActivitySample(start: start, end: end, bundleID: "com.t3tools.t3code",
                                        appName: "T3 Code", window: "project-\(bucket) / sprint work")
            } else if bucket == 48 {
                sample = ActivitySample(start: start, end: end, bundleID: "com.apple.Safari",
                                        appName: "Safari", window: "Home / X · x.com/home")
            } else if bucket == 49 {
                sample = ActivitySample(start: start, end: end, bundleID: "com.apple.Safari",
                                        appName: "Safari", window: "Reading RFC-9110 HTTP Semantics")
            } else if bucket == 50 {
                sample = ActivitySample(start: start, end: end, bundleID: "com.apple.dt.Xcode",
                                        appName: "Xcode", window: "legacy-corp / backend")
            } else if bucket == 51 {
                sample = ActivitySample(start: start, end: end, bundleID: "com.tencent.xinWeChat",
                                        appName: "WeChat", window: "Weixin")
            } else {
                sample = ActivitySample(start: start, end: end, bundleID: "com.t3tools.t3code",
                                        appName: "T3 Code", window: "unclassified-\(bucket) / exploration")
            }
            samples.append(sample)
        }

        let startClock = ContinuousClock.now
        let snapshot = try XCTUnwrap(TimeAuditAnalyzer.analyze(
            samples14d: samples,
            externalDaySamples: nil,
            dayInterval: dayInterval,
            interval7d: interval7d,
            interval14d: interval14d,
            config: config,
            legacyRules: legacy
        ))
        let elapsed = startClock.duration(to: .now)
        // Must complete rapidly even in Debug builds (previous uncompiled ICU matcher took >15s).
        XCTAssertLessThan(elapsed, .seconds(2), "22k-sample single-pass audit took \(elapsed)")

        // Verify exact parity with standalone TimeBreakdownEngine & ClarificationDetector on a representative subset.
        let sampleSlice = Array(samples.suffix(1200))
        let sliceDay = sampleSlice.filter { $0.start < dayInterval.end && $0.end > dayInterval.start }
        let slice7d = sampleSlice.filter { $0.start < interval7d.end && $0.end > interval7d.start }
        let combined = try XCTUnwrap(TimeAuditAnalyzer.analyze(
            samples14d: sampleSlice,
            externalDaySamples: nil,
            dayInterval: dayInterval,
            interval7d: interval7d,
            interval14d: interval14d,
            config: config,
            legacyRules: legacy
        ))
        XCTAssertEqual(combined.selectedDay, TimeBreakdownEngine.compute(samples: sliceDay, in: dayInterval, config: config, legacyRules: legacy))
        XCTAssertEqual(combined.recent7d, TimeBreakdownEngine.compute(samples: slice7d, in: interval7d, config: config, legacyRules: legacy))
        XCTAssertEqual(combined.recent14d, TimeBreakdownEngine.compute(samples: sampleSlice, in: interval14d, config: config, legacyRules: legacy))
        XCTAssertEqual(combined.clarifications, ClarificationDetector.detect(samples: sampleSlice, in: interval14d, config: config, legacyRules: legacy))
        XCTAssertGreaterThan(snapshot.recent14d.classifiedSeconds, 0)
        XCTAssertFalse(snapshot.clarifications.isEmpty)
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
