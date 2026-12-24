import Foundation

enum AssistantService {
    /// Strict JSON schema compatible with Codex CLI (`--output-schema`), Claude CLI (`--json-schema`),
    /// agy CLI (`--json-schema`), and HTTP JSON-mode providers.
    static var jsonSchema: [String: Any] {
        let action: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "required": [
                "type", "tagID", "tagName", "colorName", "category",
                "matchType", "pattern", "bundleFilter", "note", "text",
                "startISO", "endISO", "bundleID"
            ],
            "properties": [
                "type": [
                    "type": "string",
                    "enum": ["addRule", "removeRule", "addTag", "renameTag", "addMemory", "addTimeOverride"]
                ],
                "tagID": ["type": "string"],
                "tagName": ["type": "string"],
                "colorName": ["type": "string"],
                "category": ["type": "string"],
                "matchType": ["type": "string"],
                "pattern": ["type": "string"],
                "bundleFilter": ["type": "string"],
                "note": ["type": "string"],
                "text": ["type": "string"],
                "startISO": ["type": "string"],
                "endISO": ["type": "string"],
                "bundleID": ["type": "string"]
            ]
        ]
        let followUp: [String: Any] = [
            "type": "object",
            "additionalProperties": false,
            "required": ["question", "suggestedPattern", "suggestedTagID"],
            "properties": [
                "question": ["type": "string"],
                "suggestedPattern": ["type": "string"],
                "suggestedTagID": ["type": "string"]
            ]
        ]
        return [
            "type": "object",
            "additionalProperties": false,
            "required": ["reply", "actions", "followUpQuestions"],
            "properties": [
                "reply": ["type": "string"],
                "actions": ["type": "array", "items": action],
                "followUpQuestions": ["type": "array", "items": followUp]
            ]
        ]
    }

    static func buildPrompt(
        userMessage: String,
        history: [AssistantChatMessage],
        config: TimeAuditConfig,
        legacyRules: ProjectCategoryRules,
        breakdown14d: TimeBreakdown,
        breakdown7d: TimeBreakdown,
        clarifications: [ClarificationItem],
        recentReports: [StoredReport],
        language: String
    ) -> String {
        let tagsSummary = config.sortedTags.map { tag -> String in
            "  - id=\"\(tag.id)\" name=\"\(tag.name)\" color=\"\(tag.colorName)\" category=\"\(tag.category.rawValue)\""
        }.joined(separator: "\n")

        let rulesSummary: String = config.rules.isEmpty
            ? "  (no rules yet)"
            : config.rules.prefix(60).map { rule -> String in
                let tagName = config.tag(forID: rule.tagID)?.name ?? rule.tagID
                let filter = rule.bundleFilter.map { " [bundle:\($0)]" } ?? ""
                return "  - \(rule.matchType.rawValue)(\"\(rule.pattern)\")\(filter) -> \(rule.tagID) (\(tagName))"
            }.joined(separator: "\n")

        let memoriesSummary: String = config.memories.isEmpty
            ? "  (none)"
            : config.memories.prefix(25).map { "  - \($0.text)" }.joined(separator: "\n")

        func formatBreakdown(_ label: String, _ b: TimeBreakdown) -> String {
            guard b.totalSeconds > 0 else { return "\(label): no recorded activity." }
            let tagsLine = b.tagSlices.map { s in
                let pct = Int((s.seconds / b.totalSeconds * 100).rounded())
                return "\(s.tagName) (\(s.tagID)): \(formatDuration(s.seconds)) (\(pct)%)"
            }.joined(separator: "; ")
            let projsLine = b.projectSlices.prefix(15).map { p in
                let tagPart = p.tagName.map { "[\($0)]" } ?? "[Unclassified]"
                return "\(p.displayName) (\(p.appName)) \(tagPart) \(formatDuration(p.seconds))"
            }.joined(separator: "; ")
            return """
            \(label) (total \(formatDuration(b.totalSeconds)), \(b.classifiedPercentage)% classified, black-box unclassified \(formatDuration(b.blackBoxSeconds))):
              Tags: \(tagsLine)
              Top projects/windows: \(projsLine)
            """
        }

        let clarificationsSummary: String = clarifications.isEmpty
            ? "  (none pending)"
            : clarifications.prefix(12).map { item -> String in
                let kindLabel = item.kind == .blackBoxSession ? "black-box" : "unclassified"
                var extra = ""
                if let s = item.blockStart, let e = item.blockEnd {
                    let iso = ISO8601DateFormatter()
                    extra = " startISO=\(iso.string(from: s)) endISO=\(iso.string(from: e)) bundleID=\(item.bundleID)"
                } else {
                    extra = " suggestedPattern=\"\(item.suggestedPattern)\" matchType=\(item.suggestedMatchType.rawValue) sample=\"\(item.sampleWindow.prefix(80))\""
                }
                return "  - [\(kindLabel)] \(item.title) (\(item.subtitle))\(extra)"
            }.joined(separator: "\n")

        let reportsSummary: String = recentReports.prefix(7).compactMap { r -> String? in
            guard let content = r.content else { return nil }
            let itemsLine = content.items.prefix(8).map {
                "\($0.project) [\($0.responsibility.rawValue)/\($0.actor.rawValue)/\($0.status.rawValue)]"
            }.joined(separator: ", ")
            return "  - \(r.period.kind.rawValue) \(r.period.label): \(content.headline ?? "") | items: \(itemsLine)"
        }.joined(separator: "\n")

        let historyText = history.suffix(10).map { msg -> String in
            let role = msg.role == .user ? "User" : "Assistant"
            return "\(role): \(msg.text)"
        }.joined(separator: "\n")

        let legacyBlock = legacyRules.promptGuidance.map { "\nLegacy keywords:\n\($0)\n" } ?? ""

        return """
        You are DaySpool's local AI Time Audit & Classification Assistant. Reply in \(language).
        All numbers below are computed locally from the user's SQLite activity database — NEVER invent or fabricate durations.
        Do not call external tools. Output ONLY a single valid JSON object matching the schema.

        What you can do via the `actions` array (use empty string "" for unused fields):
        1. `addRule`: create/update a deterministic classification rule.
           Required: `tagID` (existing tag id), `matchType` ("windowContains"|"bundleEquals"|"appContains"|"windowRegex"|"projectContains"), `pattern` (keyword/regex). Optional: `bundleFilter`, `note`.
        2. `removeRule`: delete rules matching `pattern`.
        3. `addTag`: add a new tag. Required: `tagID` (slug like "health"), `tagName`, `colorName` ("blue"|"indigo"|"teal"|"orange"|"green"|"rose"|"purple"|"gray"), `category` ("work"|"personal"|"other").
        4. `renameTag`: rename/update an existing tag. Required: `tagID`, `tagName`. Optional: `colorName`, `category`.
        5. `addMemory`: persist a user-confirmed boundary or attribution rule (e.g. "Windows Neo release verification is delegated/observed") into `text`.
        6. `addTimeOverride`: tag a specific black-box time block. Required: `startISO`, `endISO`, `bundleID`, `tagID`. Optional: `note`.

        Guidelines:
        - When the user confirms classifications, boundaries, or tag renames, emit the corresponding `actions` immediately so DaySpool applies them right away.
        - When asking the user to clarify unclassified items or ambiguous projects, put concise, concrete items in `followUpQuestions` (each with `question`, `suggestedPattern`, and `suggestedTagID` when applicable, or "" otherwise) so the user can confirm with one click.
        - Keep `reply` concise, insightful, and grounded in the exact numbers below.

        === Current Tags ===
        \(tagsSummary)

        === Current Deterministic Rules ===
        \(rulesSummary)\(legacyBlock)

        === Saved Memories ===
        \(memoriesSummary)

        === Exact Time Breakdowns ===
        \(formatBreakdown("Last 7 days", breakdown7d))
        \(formatBreakdown("Last 14 days", breakdown14d))

        === Pending Unclassified & Black-Box Items ===
        \(clarificationsSummary)

        === Recent AI Reports ===
        \(reportsSummary.isEmpty ? "  (none)" : reportsSummary)

        === Recent Conversation ===
        \(historyText.isEmpty ? "(new conversation)" : historyText)

        === Current User Message ===
        \(userMessage)

        Return ONLY valid JSON:
        {"reply": string, "actions": [{"type": "...", "tagID": "", "tagName": "", "colorName": "", "category": "", "matchType": "", "pattern": "", "bundleFilter": "", "note": "", "text": "", "startISO": "", "endISO": "", "bundleID": ""}], "followUpQuestions": [{"question": string, "suggestedPattern": string, "suggestedTagID": string}]}
        """
    }

    static func send(
        userMessage: String,
        history: [AssistantChatMessage],
        config: TimeAuditConfig,
        legacyRules: ProjectCategoryRules,
        breakdown14d: TimeBreakdown,
        breakdown7d: TimeBreakdown,
        clarifications: [ClarificationItem],
        recentReports: [StoredReport],
        language: String,
        client: any ReportSummarizingClient
    ) async throws -> AssistantReply {
        let prompt = buildPrompt(
            userMessage: userMessage,
            history: history,
            config: config,
            legacyRules: legacyRules,
            breakdown14d: breakdown14d,
            breakdown7d: breakdown7d,
            clarifications: clarifications,
            recentReports: recentReports,
            language: language
        )
        let raw = try await client.completeStructuredJSON(prompt: prompt, jsonSchema: jsonSchema)
        guard let decoded = ReportPromptBuilder.decodeJSON(AssistantReply.self, from: raw) else {
            throw ReportProviderError.invalidReport(client.displayName)
        }
        return decoded
    }

    /// Applies structured actions emitted by the Assistant to `config` and returns concise human-readable summaries.
    static func applyActions(_ actions: [AssistantAction], to config: inout TimeAuditConfig) -> [String] {
        var summaries: [String] = []
        let iso = ISO8601DateFormatter()

        for action in actions {
            switch action.type {
            case .addTag:
                let rawID = (action.tagID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let rawName = (action.tagName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawName.isEmpty else { continue }
                let slug = rawID.isEmpty
                    ? rawName.lowercased().replacingOccurrences(of: " ", with: "-")
                    : rawID.lowercased()
                let color = ActivityTag.availableColors.contains(action.colorName ?? "")
                    ? (action.colorName ?? "blue") : "blue"
                let cat = ReportContent.Category(rawValue: action.category ?? "") ?? .other
                config.upsertTag(ActivityTag(id: slug, name: rawName, colorName: color, category: cat))
                summaries.append("Added tag: \(rawName)")

            case .renameTag:
                let rawID = (action.tagID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let rawName = (action.tagName ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawID.isEmpty, !rawName.isEmpty, var existing = config.tag(forID: rawID) else { continue }
                let oldName = existing.name
                existing.name = rawName
                if let color = action.colorName, ActivityTag.availableColors.contains(color) {
                    existing.colorName = color
                }
                if let catStr = action.category, let cat = ReportContent.Category(rawValue: catStr) {
                    existing.category = cat
                }
                config.upsertTag(existing)
                summaries.append("Updated tag: \(oldName) → \(rawName)")

            case .addRule:
                let pat = (action.pattern ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !pat.isEmpty else { continue }
                let resolvedTag = config.tag(matchingNameOrID: action.tagID ?? "")
                    ?? config.tag(matchingNameOrID: action.tagName ?? "")
                guard let tag = resolvedTag else { continue }
                let matchType = ClassificationRule.MatchType(rawValue: action.matchType ?? "") ?? .windowContains
                let filter = (action.bundleFilter ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let rule = ClassificationRule(
                    tagID: tag.id,
                    matchType: matchType,
                    pattern: pat,
                    bundleFilter: filter.isEmpty ? nil : filter,
                    note: action.note
                )
                config.upsertRule(rule)
                summaries.append("Rule: \"\(pat)\" → \(tag.name)")

            case .removeRule:
                let pat = (action.pattern ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !pat.isEmpty else { continue }
                let before = config.rules.count
                config.removeRules(matchingPattern: pat)
                if config.rules.count < before {
                    summaries.append("Removed rule: \"\(pat)\"")
                }

            case .addMemory:
                let text = (action.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                config.addMemory(text)
                summaries.append("Saved preference: \(String(text.prefix(48)))")

            case .addTimeOverride:
                guard let sStr = action.startISO, let eStr = action.endISO,
                      let start = iso.date(from: sStr), let end = iso.date(from: eStr),
                      let tag = config.tag(matchingNameOrID: action.tagID ?? "") else { continue }
                let bundle = (action.bundleID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                config.addOverride(TimeBlockOverride(start: start, end: end, bundleID: bundle, tagID: tag.id, note: action.note))
                summaries.append("Tagged block → \(tag.name)")
            }
        }
        return summaries
    }

    private static func formatDuration(_ seconds: TimeInterval) -> String {
        let mins = Int((seconds / 60).rounded())
        if mins >= 60 {
            let h = mins / 60
            let m = mins % 60
            return m > 0 ? "\(h)h \(m)m" : "\(h)h"
        }
        return "\(max(1, mins))m"
    }
}
