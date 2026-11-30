import XCTest

@testable import MacIDMApp

final class TaskTableColumnLayoutTests: XCTestCase {
    // MARK: Column visibility migration

    func testMergedColumnStaysVisibleWhenOnlyOneLegacyHalfWasHidden() {
        XCTAssertTrue(TaskTableColumnLayout.isVisible(TaskTableColumnID.statusProgress, hiddenColumns: ["status"]))
        XCTAssertTrue(TaskTableColumnLayout.isVisible(TaskTableColumnID.statusProgress, hiddenColumns: ["progress"]))
        XCTAssertEqual(TaskTableColumnLayout.normalizedHiddenColumns(["speed", "progress"]), ["speed"])
    }

    func testMergedColumnIsHiddenWhenBothLegacyHalvesWereHidden() {
        let migrated = TaskTableColumnLayout.normalizedHiddenColumns(["status", "date", "progress"])
        XCTAssertEqual(migrated, ["date", TaskTableColumnID.statusProgress])
        XCTAssertFalse(TaskTableColumnLayout.isVisible("status", hiddenColumns: ["status", "progress"]))
    }

    func testNormalizationIsIdempotentForTheMergedColumn() {
        // Counterexample for a naive "hide only if both legacy ids" rule:
        // a user who hides the merged column after migration must stay hidden.
        let once = TaskTableColumnLayout.normalizedHiddenColumns([TaskTableColumnID.statusProgress, "size"])
        XCTAssertEqual(TaskTableColumnLayout.normalizedHiddenColumns(once), once)
        XCTAssertFalse(TaskTableColumnLayout.isVisible(TaskTableColumnID.statusProgress, hiddenColumns: once))
    }

    func testTogglingALegacyMenuIdTogglesTheMergedColumnAndPersistsNewFormat() {
        let hidden = TaskTableColumnLayout.toggling("progress", in: ["status"])
        XCTAssertEqual(hidden, [TaskTableColumnID.statusProgress])
        XCTAssertEqual(TaskTableColumnLayout.toggling("status", in: hidden), [])
    }

    func testFilenameColumnCannotBeHidden() {
        XCTAssertEqual(TaskTableColumnLayout.toggling("filename", in: []), [])
        XCTAssertTrue(TaskTableColumnLayout.isVisible("filename", hiddenColumns: ["filename"]))
    }

    // MARK: Cell decisions

    func testNeverTransferredDurationShowsDashInsteadOfZero() {
        XCTAssertEqual(TaskTableCellPresentation.durationText(0), "—")
        XCTAssertEqual(TaskTableCellPresentation.durationText(.nan), "—")
        XCTAssertEqual(TaskTableCellPresentation.durationText(65), "01:05")
    }

    func testSizeIsNotApplicableOnlyForRowsWithoutAMeaningfulTotal() {
        XCTAssertEqual(TaskTableCellPresentation.sizeText(totalBytes: nil, status: .failed), "—")
        XCTAssertEqual(TaskTableCellPresentation.sizeText(totalBytes: 0, status: .failed), "—")
        XCTAssertEqual(
            TaskTableCellPresentation.sizeText(totalBytes: nil, status: .running),
            DisplayFormatting.byteCount(nil)
        )
        // A genuinely empty completed file keeps its real size.
        XCTAssertEqual(
            TaskTableCellPresentation.sizeText(totalBytes: 0, status: .completed),
            DisplayFormatting.byteCount(0)
        )
    }

    func testStatusProgressModeShowsBarOnlyWhileTransferring() {
        let mode = TaskTableCellPresentation.statusProgressMode
        XCTAssertEqual(mode(.running), .progress(showsStatusText: false))
        XCTAssertEqual(mode(.verifying), .progress(showsStatusText: true))
        XCTAssertEqual(mode(.probing), .progress(showsStatusText: true))
        for status in [AppTaskStatus.completed, .failed, .paused, .queued, .cancelled] {
            XCTAssertEqual(TaskTableCellPresentation.statusProgressMode(status: status), .label, "\(status)")
        }
    }

    // MARK: Drag-out / Quick Look eligibility

    func testOnlyCompletedRowsWithAnExistingFileExposeTheirFile() {
        var task = makeTask(status: .completed)
        XCTAssertEqual(
            TaskFileAccessPolicy.availableFileURL(for: task, fileExists: { _ in true }),
            URL(fileURLWithPath: task.destinationPath)
        )
        XCTAssertNil(TaskFileAccessPolicy.availableFileURL(for: task, fileExists: { _ in false }))
        task.fileMissing = true
        XCTAssertNil(TaskFileAccessPolicy.availableFileURL(for: task, fileExists: { _ in true }))
        XCTAssertNil(
            TaskFileAccessPolicy.availableFileURL(for: makeTask(status: .paused), fileExists: { _ in true }))
    }

    func testSpaceKeepsPauseResumeWhenTheSelectionIsControllable() {
        let completed = makeTask(status: .completed)
        let running = makeTask(status: .running)
        XCTAssertEqual(
            TaskFileAccessPolicy.spaceAction(for: [completed, running], fileExists: { _ in true }),
            .togglePauseResume
        )
        XCTAssertEqual(TaskFileAccessPolicy.spaceAction(for: [completed], fileExists: { _ in true }), .quickLook)
        XCTAssertEqual(TaskFileAccessPolicy.spaceAction(for: [], fileExists: { _ in true }), .none)
    }

    private func makeTask(status: AppTaskStatus) -> AppTask {
        AppTask(
            id: UUID(),
            sourceURL: "https://example.com/file.zip",
            destinationPath: "/tmp/macidm-column-\(UUID().uuidString).zip",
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
}
