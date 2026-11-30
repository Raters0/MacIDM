import XCTest

@testable import MacIDMApp

final class TaskDetailStatsPresentationTests: XCTestCase {
    func testRunningTaskShowsSpeedRemainingAndSize() {
        var task = makeTask(status: .running)
        task.receivedBytes = 1_000
        task.totalBytes = 3_000
        task.bytesPerSecond = 100
        let stats = TaskDetailStatsPresentation.stats(for: task)
        XCTAssertEqual(stats.map(\.kind), [.speed, .remaining, .size])
        XCTAssertEqual(stats[0].value, DisplayFormatting.speed(100))
        XCTAssertEqual(stats[1].value, DisplayFormatting.duration(20))
        XCTAssertEqual(stats[2].value, DisplayFormatting.byteCount(3_000))
    }

    func testRunningTaskWithoutSpeedKeepsTheRemainingTileAsDash() {
        // Counterexample for an estimate divided by zero: a stalled transfer
        // must not show an infinite or zero remaining time.
        var task = makeTask(status: .running)
        task.receivedBytes = 1_000
        task.totalBytes = 3_000
        XCTAssertNil(TaskDetailStatsPresentation.remainingSeconds(task))
        XCTAssertEqual(TaskDetailStatsPresentation.stats(for: task)[1].value, "—")
    }

    func testRemainingTimeNeedsAKnownLargerTotal() {
        var task = makeTask(status: .running)
        task.bytesPerSecond = 100
        task.receivedBytes = 1_000
        XCTAssertNil(TaskDetailStatsPresentation.remainingSeconds(task))
        task.totalBytes = 1_000
        XCTAssertNil(TaskDetailStatsPresentation.remainingSeconds(task))
    }

    func testCompletedTaskShowsSizeDurationAndAverageSpeedWhenRecorded() {
        var task = makeTask(status: .completed)
        task.receivedBytes = 4_000
        task.totalBytes = 4_000
        task.activeTransferDuration = 8
        task.averageSpeed = 500
        let stats = TaskDetailStatsPresentation.stats(for: task)
        XCTAssertEqual(stats.map(\.kind), [.size, .duration, .averageSpeed])
        XCTAssertEqual(stats[1].value, DisplayFormatting.duration(8))
        XCTAssertEqual(stats[2].value, DisplayFormatting.speed(500))
    }

    func testCompletedTaskWithoutTimingShowsOnlySize() {
        var task = makeTask(status: .completed)
        task.totalBytes = 4_000
        XCTAssertEqual(TaskDetailStatsPresentation.stats(for: task).map(\.kind), [.size])
    }

    func testPartiallyReceivedPausedTaskShowsReceivedBeforeSize() {
        var task = makeTask(status: .paused)
        task.receivedBytes = 1_000
        task.totalBytes = 3_000
        XCTAssertEqual(TaskDetailStatsPresentation.stats(for: task).map(\.kind), [.received, .size])
    }

    func testFailedTaskBeforeAnyByteShowsOnlySize() {
        let task = makeTask(status: .failed)
        XCTAssertEqual(TaskDetailStatsPresentation.stats(for: task).map(\.kind), [.size])
    }

    private func makeTask(status: AppTaskStatus) -> AppTask {
        AppTask(
            id: UUID(),
            sourceURL: "https://example.com/file.zip",
            destinationPath: "/tmp/macidm-detail-\(UUID().uuidString).zip",
            maximumParallelRequests: 8,
            expectedSHA256: nil,
            browserClientID: nil,
            browserSubmissionType: nil,
            browserSubmissionKey: nil,
            createdAt: Date(),
            updatedAt: Date(),
            status: status,
            receivedBytes: 0,
            totalBytes: nil,
            bytesPerSecond: 0,
            speedHistory: [],
            sha256: nil,
            verification: nil,
            errorCode: nil,
            errorMessage: nil,
            segments: []
        )
    }

    func testStatTileSplitsNumberFromUnitAndKeepsUnitlessValuesWhole() {
        XCTAssertEqual(DetailStatTile.split("14.3 MB/s").number, "14.3")
        XCTAssertEqual(DetailStatTile.split("14.3 MB/s").unit, "MB/s")
        XCTAssertEqual(DetailStatTile.split("450.7 MB").unit, "MB")
        XCTAssertNil(DetailStatTile.split("00:32").unit)
        XCTAssertNil(DetailStatTile.split("—").unit)
        XCTAssertEqual(DetailStatTile.split("未知 大小").number, "未知 大小")
    }
}
