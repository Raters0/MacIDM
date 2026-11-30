import XCTest

@testable import MacIDMApp

@MainActor
final class TaskRemovalUndoTests: XCTestCase {
    // MARK: Pure rules

    func testActiveAndQueuedRecordsComeBackPausedAndNeverAutoResume() {
        let queueID = UUID()
        for status in [AppTaskStatus.queued, .probing, .running, .pausing, .verifying] {
            var task = makeTask(status: status)
            task.bytesPerSecond = 1_000
            task.queueID = queueID
            let restored = TaskRemovalUndo.restoredTask(task, existingQueueIDs: [queueID], now: Date())
            XCTAssertEqual(restored.status, .paused, "\(status)")
            XCTAssertEqual(restored.bytesPerSecond, 0)
            XCTAssertEqual(restored.queueID, queueID)
        }
        XCTAssertEqual(
            TaskRemovalUndo.restoredTask(makeTask(status: .completed), existingQueueIDs: [], now: Date()).status,
            .completed
        )
    }

    func testRestoredRecordFallsBackToMainQueueWhenItsQueueWasDeleted() {
        var task = makeTask(status: .paused)
        task.queueID = UUID()
        XCTAssertNil(TaskRemovalUndo.restoredTask(task, existingQueueIDs: [], now: Date()).queueID)
    }

    func testCLIAndBrowserTakeoverRecordsAreNotUndoable() {
        var cli = makeTask(status: .completed)
        cli.browserSubmissionType = "cli"
        XCTAssertFalse(TaskRemovalUndo.isUndoable(cli, hasBrowserTakeover: false))
        XCTAssertFalse(TaskRemovalUndo.isUndoable(makeTask(status: .paused), hasBrowserTakeover: true))
        // A finished browser-originated download keeps its takeover record
        // as bookkeeping; that must not block undo.
        XCTAssertTrue(TaskRemovalUndo.isUndoable(makeTask(status: .completed), hasBrowserTakeover: true))
        XCTAssertTrue(TaskRemovalUndo.isUndoable(makeTask(status: .failed), hasBrowserTakeover: true))
        XCTAssertFalse(TaskRemovalUndo.isUndoable(makeTask(status: .takeoverPending), hasBrowserTakeover: false))
        XCTAssertTrue(TaskRemovalUndo.isUndoable(makeTask(status: .failed), hasBrowserTakeover: false))
    }

    func testReinsertionRestoresOriginalPositions() {
        let list = (0..<5).map { _ in makeTask(status: .completed) }
        let removed: Set<UUID> = [list[0].id, list[2].id, list[4].id]
        let snapshots = TaskRemovalUndo.snapshots(of: removed, in: list, isUndoable: { _ in true }, vaultEntries: [:])
        var remaining = list.filter { !removed.contains($0.id) }

        let restored = TaskRemovalUndo.reinsert(snapshots, into: &remaining) { $0 }

        XCTAssertEqual(remaining.map(\.id), list.map(\.id))
        XCTAssertEqual(Set(restored), removed)
        // A record that is present again is never duplicated.
        XCTAssertTrue(TaskRemovalUndo.reinsert(snapshots, into: &remaining) { $0 }.isEmpty)
        XCTAssertEqual(remaining.count, list.count)
    }

    // MARK: Model + store wiring

    func testUndoAndRedoKeepTheListAndTheStoreConsistent() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskRemovalUndoTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let stateDirectory = directory.appendingPathComponent("state")
        let model = AppModel(
            storeDirectory: stateDirectory,
            settings: AppSettings(defaults: makeIsolatedDefaults()),
            useEnvironmentFFmpeg: false
        )
        for name in ["a.bin", "b.bin"] {
            try model.addDownload(
                urlString: "https://example.com/\(name)",
                destination: directory.appendingPathComponent(name),
                maximumParallelRequests: 2,
                expectedSHA256: nil,
                startImmediately: false
            )
        }
        let originalOrder = model.tasks.map(\.id)
        let target = try XCTUnwrap(model.tasks.last)

        let undoManager = UndoManager()
        undoManager.groupsByEvent = false

        undoManager.beginUndoGrouping()
        model.removeRecords([target.id], undoManager: undoManager)
        undoManager.endUndoGrouping()
        XCTAssertNil(model.task(with: target.id))
        try model.persist()
        XCTAssertFalse(try AppTaskStore(directory: stateDirectory).load().contains { $0.id == target.id })
        XCTAssertTrue(undoManager.canUndo)
        XCTAssertLessThanOrEqual(undoManager.levelsOfUndo, TaskRemovalUndo.maximumDepth)

        undoManager.undo()
        XCTAssertEqual(model.tasks.map(\.id), originalOrder)
        XCTAssertNotEqual(model.task(with: target.id)?.status.isActive, true)
        try model.persist()
        let restoredStore = try AppTaskStore(directory: stateDirectory).load()
        XCTAssertEqual(restoredStore.filter { $0.id == target.id }.count, 1)
        XCTAssertTrue(undoManager.canRedo)

        undoManager.redo()
        XCTAssertNil(model.task(with: target.id))
        try model.persist()
        XCTAssertFalse(try AppTaskStore(directory: stateDirectory).load().contains { $0.id == target.id })
        XCTAssertTrue(undoManager.canUndo)
    }

    // MARK: Move to Trash

    func testTrashRemovalIsUndoableOnlyForIdleRecordsAndPermanentDeletionNever() {
        XCTAssertTrue(
            TaskRemovalUndo.isUndoable(
                makeTask(status: .completed), hasBrowserTakeover: false, fileRemoval: .moveToTrash)
        )
        XCTAssertFalse(
            TaskRemovalUndo.isUndoable(
                makeTask(status: .running), hasBrowserTakeover: false, fileRemoval: .moveToTrash)
        )
        XCTAssertFalse(
            TaskRemovalUndo.isUndoable(
                makeTask(status: .completed), hasBrowserTakeover: false, fileRemoval: .deletePermanently)
        )
    }

    func testPutBackMovesFilesHomeAndNeverOverwritesAnOccupiedPath() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskRemovalUndoTests-\(UUID().uuidString)")
        let trash = directory.appendingPathComponent("Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let movedHome = directory.appendingPathComponent("home/a.bin")
        try Data("a".utf8).write(to: trash.appendingPathComponent("a.bin"))
        let occupied = directory.appendingPathComponent("b.bin")
        try Data("new".utf8).write(to: occupied)
        try Data("old".utf8).write(to: trash.appendingPathComponent("b.bin"))
        let gone = directory.appendingPathComponent("c.bin")

        let failed = AppModel.putBackTrashedFiles([
            TrashedFile(originalURL: movedHome, trashedURL: trash.appendingPathComponent("a.bin")),
            TrashedFile(originalURL: occupied, trashedURL: trash.appendingPathComponent("b.bin")),
            TrashedFile(originalURL: gone, trashedURL: trash.appendingPathComponent("c.bin")),
        ])

        XCTAssertEqual(try Data(contentsOf: movedHome), Data("a".utf8))
        XCTAssertEqual(try Data(contentsOf: occupied), Data("new".utf8))
        XCTAssertTrue(FileManager.default.fileExists(atPath: trash.appendingPathComponent("b.bin").path))
        XCTAssertEqual(failed, [gone.standardizedFileURL])
    }

    func testUndoingMoveToTrashPutsTheFileBackAndRestoresTheCompletedRecord() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("TaskRemovalUndoTests-\(UUID().uuidString)")
        let trash = directory.appendingPathComponent("Trash")
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = AppModel(
            storeDirectory: directory.appendingPathComponent("state"),
            settings: AppSettings(defaults: makeIsolatedDefaults()),
            useEnvironmentFFmpeg: false
        )
        // Fake Trash: a plain directory, so the real Trash is never touched.
        model.trashFile = { url in
            let destination = trash.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }
        let destination = directory.appendingPathComponent("done.bin")
        try model.addDownload(
            urlString: "https://example.com/done.bin",
            destination: destination,
            maximumParallelRequests: 2,
            expectedSHA256: nil,
            startImmediately: false
        )
        let taskID = try XCTUnwrap(model.tasks.first?.id)
        try Data("content".utf8).write(to: destination)
        model.update(taskID) { $0.status = .completed }

        let undoManager = UndoManager()
        undoManager.groupsByEvent = false
        undoManager.beginUndoGrouping()
        model.removeRecords([taskID], fileRemoval: .moveToTrash, undoManager: undoManager)
        undoManager.endUndoGrouping()
        XCTAssertNil(model.task(with: taskID))
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

        undoManager.undo()
        XCTAssertEqual(model.task(with: taskID)?.status, .completed)
        XCTAssertEqual(model.task(with: taskID)?.fileMissing, false)
        XCTAssertEqual(try Data(contentsOf: destination), Data("content".utf8))
    }

    private func makeTask(status: AppTaskStatus) -> AppTask {
        AppTask(
            id: UUID(),
            sourceURL: "https://example.com/file.zip",
            destinationPath: "/tmp/macidm-undo-\(UUID().uuidString).zip",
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
