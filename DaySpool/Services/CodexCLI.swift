import Darwin
import Foundation

struct CodexCLI: ReportSummarizingClient {
    let executable: URL
    var model: String = ""
    var timeout: Duration = .seconds(900)

    var displayName: String {
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        return m.isEmpty ? "Codex CLI" : "Codex CLI · \(m)"
    }

    enum Failure: LocalizedError {
        case couldNotStart, failed, timedOut, invalidReport
        var errorDescription: String? {
            switch self {
            case .couldNotStart: "DaySpool couldn’t start Codex CLI. Check the executable in Settings."
            case .failed: "Codex couldn’t generate this report. Check your Codex CLI login and connectivity, then retry."
            case .timedOut: "Codex took too long to respond. The report can be retried."
            case .invalidReport: "Codex did not return a report with usable sources."
            }
        }
    }

    static func locate(override: String, environment: [String: String] = ProcessInfo.processInfo.environment) -> URL? {
        CLILocator.locate(binary: "codex", override: override, environment: environment)
    }

    func summarize(kind: ReportKind, input: [ReportInput], language: String, timeContext: String? = nil,
                   categoryRules: ProjectCategoryRules = .empty, auditConfig: TimeAuditConfig = .defaultConfig()) async throws -> ReportContent {
        let prompt = try ReportPromptBuilder.buildPrompt(kind: kind, input: input, language: language,
                                                         timeContext: timeContext, categoryRules: categoryRules, auditConfig: auditConfig)
        let text = try await completeStructuredJSON(prompt: prompt, jsonSchema: ReportPromptBuilder.jsonSchema)
        guard let output = ReportPromptBuilder.decodeReportJSON(from: text) else {
            throw Failure.invalidReport
        }
        return output
    }

    func completeStructuredJSON(prompt: String, jsonSchema: [String: Any]) async throws -> String {
        try Task.checkCancellation()
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("DaySpool-Codex-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false,
                                                attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: folder) }
        let schemaURL = folder.appendingPathComponent("schema.json")
        let resultURL = folder.appendingPathComponent("report.json")
        try JSONSerialization.data(withJSONObject: jsonSchema, options: [.sortedKeys]).write(to: schemaURL)

        var args = [
            "--ask-for-approval", "never", "exec", "--sandbox", "read-only",
            "--ephemeral", "--skip-git-repo-check", "--ignore-user-config", "--color", "never",
            "--disable", "shell_tool", "--disable", "hooks", "--disable", "apps",
            "--disable", "plugins", "--disable", "multi_agent", "--disable", "memories",
            "-c", "web_search=\"disabled\"", "-c", "project_doc_max_bytes=0",
            "--output-schema", schemaURL.path, "--output-last-message", resultURL.path
        ]
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedModel.isEmpty {
            args.append(contentsOf: ["--model", trimmedModel])
        }
        args.append("-")

        let child = SubprocessRunner(executable: executable, arguments: args, directory: folder, captureStdout: false)
        let status: Int32
        do {
            status = try await withThrowingTaskGroup(of: Int32.self) { group in
                group.addTask {
                    do {
                        return try await child.run(stdin: Data(prompt.utf8), providerName: "Codex CLI").0
                    } catch ReportProviderError.couldNotStart {
                        throw Failure.couldNotStart
                    }
                }
                group.addTask {
                    try await Task.sleep(for: timeout)
                    throw Failure.timedOut
                }
                defer { group.cancelAll() }
                guard let status = try await group.next() else { throw Failure.failed }
                return status
            }
        } catch let failure as Failure {
            throw failure
        }
        try Task.checkCancellation()
        guard status == 0 else { throw Failure.failed }
        guard let bytes = try? Data(contentsOf: resultURL), bytes.count <= 256_000,
              let text = String(data: bytes, encoding: .utf8) else {
            throw Failure.invalidReport
        }
        return text
    }
}
