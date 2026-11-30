import Foundation

/// Builds the redacted, task-scoped support bundle exported from a failed
/// task's detail panel. Only non-identifying task fields and ordinary-log
/// lines enter the file: no file names, local paths, full URLs, credential
/// values, or private-log content (Sources/AGENTS.md diagnostic-data rules).
enum TaskDiagnosticReport {
    /// A single task can outlive the log's rotation window; keep the most
    /// recent matching lines so the file stays attachable.
    static let logLineLimit = 2000

    static func make(
        task: AppTask,
        logText: String,
        appVersion: String,
        bridgeStatus: String,
        generatedAt: Date = Date()
    ) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let host =
            URL(string: task.pageURL ?? task.sourceURL)?.host ?? "unknown"
        let errorSummary =
            task.errorMessage.flatMap { redactedErrorSummary($0, task: task) }
            ?? "unavailable"
        var lines = [
            "MacIDM diagnostic report",
            "generated: \(formatter.string(from: generatedAt))",
            "app: \(appVersion)",
            "bridge: \(bridgeStatus)",
            "",
            "[task]",
            "jobID: \(task.jobID)",
            "status: \(task.status.rawValue)",
            "errorCode: \(task.errorCode ?? "unknown")",
            "errorCategory: \(task.errorCategory ?? "unknown")",
            "sourceKind: \(task.sourceKind?.rawValue ?? "http")",
            "backend: \(task.browserSubmissionType ?? "native")",
            "host: \(host)",
            "receivedBytes: \(task.receivedBytes)",
            "totalBytes: \(task.totalBytes.map(String.init) ?? "unknown")",
            "createdAt: \(formatter.string(from: task.createdAt))",
            "errorSummary: \(errorSummary)",
            "",
            "[log]",
        ]
        let matching = taskLogLines(in: logText, taskID: task.id).compactMap {
            redactedErrorSummary($0, task: task)
        }
        if matching.isEmpty {
            lines.append("(no log lines found for this task)")
        } else if matching.count > logLineLimit {
            lines.append("(older lines truncated, keeping the last \(logLineLimit))")
            lines.append(contentsOf: matching.suffix(logLineLimit))
        } else {
            lines.append(contentsOf: matching)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func redactedErrorSummary(_ text: String, task: AppTask) -> String? {
        let strippedURLs = text.replacingOccurrences(
            of: #"(?i)(?:https?|socks5h?|file)://[^\s"'<>\\]+"#,
            with: "<url>", options: .regularExpression
        )
        let strippedPaths = strippedURLs.replacingOccurrences(
            of: #"(?i)/(?:Volumes|Network|opt|private|var)/[^\n;,:：]*"#,
            with: "<path>", options: .regularExpression
        )
        let strippedTaskData = [task.destinationPath, task.filename].filter { !$0.isEmpty }.reduce(strippedPaths) {
            $0.replacingOccurrences(of: $1, with: "<file>")
        }
        return YouTubeOutputSanitizer.sanitizedErrorSummary(strippedTaskData)
    }

    /// Ordinary-log lines that reference the task. Structured lifecycle
    /// events carry `task=<uuid>`; match case-insensitively so older
    /// lowercased spellings are kept too.
    static func taskLogLines(in logText: String, taskID: UUID) -> [String] {
        let needle = taskID.uuidString.lowercased()
        return logText.split(separator: "\n", omittingEmptySubsequences: true)
            .filter { $0.lowercased().contains(needle) }
            .map(String.init)
    }
}
