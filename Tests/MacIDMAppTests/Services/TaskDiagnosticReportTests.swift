import XCTest

@testable import MacIDMApp

final class TaskDiagnosticReportTests: XCTestCase {
    func testReportKeepsOnlyRedactedIdentifiers() {
        var task = makeTask()
        task.pageURL = "https://www.example.com/watch?v=secret123"
        task.errorCode = "HTTP_ERROR"
        task.errorCategory = "server"
        let report = TaskDiagnosticReport.make(
            task: task,
            logText: "",
            appVersion: "MacIDM 1.0.4 (test)",
            bridgeStatus: "running"
        )
        XCTAssertTrue(report.contains("jobID: \(task.jobID)"))
        XCTAssertTrue(report.contains("errorCode: HTTP_ERROR"))
        XCTAssertTrue(report.contains("host: www.example.com"))
        XCTAssertFalse(report.contains("secret-title.mp4"))
        XCTAssertFalse(report.contains("/Users/someone"))
        XCTAssertFalse(report.contains("secret123"))
        XCTAssertFalse(report.contains("token=abc"))
        XCTAssertFalse(report.contains(task.sourceURL))
    }

    func testErrorSummaryDropsQueryValuesAndHomePaths() {
        var task = makeTask()
        task.errorMessage =
            "Failed https://cdn.example.com/file.mp4?token=abc while writing /Users/someone/Downloads/secret-title.mp4"
        let report = TaskDiagnosticReport.make(
            task: task, logText: "", appVersion: "test", bridgeStatus: "running")
        XCTAssertTrue(report.contains("<url>"))
        XCTAssertTrue(report.contains("<file>"))
        XCTAssertFalse(report.contains("cdn.example.com/file.mp4"))
        XCTAssertFalse(report.contains("token=abc"))
        XCTAssertFalse(report.contains("/Users/someone"))
        XCTAssertFalse(report.contains("secret-title.mp4"))
    }

    func testReportRemovesBasicHeaderAndPathsFromTaskLog() {
        let task = makeTask()
        let report = TaskDiagnosticReport.make(
            task: task,
            logText: "task=\(task.id) Authorization: Basic dXNlcjpwYXNz at /Volumes/External/hidden.mp4",
            appVersion: "test", bridgeStatus: "running"
        )
        XCTAssertTrue(report.contains("Authorization=<redacted>"))
        XCTAssertFalse(report.contains("dXNlcjpwYXNz"))
        XCTAssertFalse(report.contains("hidden.mp4"))
    }

    func testUnsanitizableErrorIsOmitted() {
        var task = makeTask()
        task.errorMessage = "\u{1}"
        let report = TaskDiagnosticReport.make(
            task: task, logText: "", appVersion: "test", bridgeStatus: "running")
        XCTAssertTrue(report.contains("errorSummary: unavailable"))
    }

    func testLogLinesAreScopedToTheTask() {
        let task = makeTask()
        let otherID = UUID()
        let log = """
            2026-11-08T01:00:00Z [info] [download] started task=\(task.id.uuidString)
            2026-11-08T01:00:01Z [info] [download] started task=\(otherID.uuidString)
            2026-11-08T01:00:02Z [error] [download] failed task=\(task.id.uuidString.lowercased())
            2026-11-08T01:00:03Z [info] [bridge] unrelated line
            """
        let lines = TaskDiagnosticReport.taskLogLines(in: log, taskID: task.id)
        XCTAssertEqual(lines.count, 2)
        XCTAssertTrue(lines[0].contains("started"))
        XCTAssertTrue(lines[1].contains("failed"))
    }

    func testEmptyLogIsMarked() {
        let report = TaskDiagnosticReport.make(
            task: makeTask(), logText: "unrelated line",
            appVersion: "test", bridgeStatus: "running")
        XCTAssertTrue(report.contains("(no log lines found for this task)"))
    }

    func testLogKeepsOnlyTheMostRecentLines() {
        let task = makeTask()
        let log = (0..<2_050)
            .map { "entry[\($0)] task=\(task.id.uuidString)" }
            .joined(separator: "\n")
        let report = TaskDiagnosticReport.make(
            task: task, logText: log, appVersion: "test", bridgeStatus: "running")
        XCTAssertTrue(report.contains("keeping the last \(TaskDiagnosticReport.logLineLimit)"))
        XCTAssertTrue(report.contains("entry[2049]"))
        XCTAssertFalse(report.contains("entry[0]"))
        XCTAssertFalse(report.contains("entry[49]"))
    }

    func testSourcePageURLOnlyOpensWebPages() {
        var task = makeTask()
        XCTAssertNil(task.sourcePageURL)
        task.pageURL = "https://www.example.com/watch?v=1"
        XCTAssertEqual(task.sourcePageURL?.absoluteString, "https://www.example.com/watch?v=1")
        task.pageURL = "http://example.com/page"
        XCTAssertNotNil(task.sourcePageURL)
        task.pageURL = "file:///Users/someone/secret.txt"
        XCTAssertNil(task.sourcePageURL)
        task.pageURL = "javascript:alert(1)"
        XCTAssertNil(task.sourcePageURL)
        task.pageURL = "not a url"
        XCTAssertNil(task.sourcePageURL)
    }

    private func makeTask() -> AppTask {
        AppTask(
            id: UUID(),
            sourceURL: "https://cdn.example.com/file.mp4?token=abc",
            destinationPath: "/Users/someone/Downloads/secret-title.mp4",
            maximumParallelRequests: 4,
            expectedSHA256: nil,
            browserClientID: nil,
            browserSubmissionType: nil,
            browserSubmissionKey: nil,
            createdAt: Date(),
            updatedAt: Date(),
            status: .failed,
            receivedBytes: 1_024,
            totalBytes: 2_048,
            bytesPerSecond: 0,
            speedHistory: [],
            sha256: nil,
            verification: nil,
            errorCode: "HTTP_ERROR",
            errorMessage: "Server returned HTTP 500",
            segments: []
        )
    }
}
