import IDMEngine
import XCTest

@testable import MacIDMApp

@MainActor
final class MainQueueSchedulingTests: XCTestCase {
    func testMainQueuePauseStatePersists() throws {
        let suiteName = "MainQueueSchedulingTests-\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suiteName) else {
            throw XCTSkip("无法创建隔离 UserDefaults")
        }
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MainQueueSchedulingTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let settings = AppSettings(defaults: defaults)
        let model = AppModel(storeDirectory: directory, settings: settings)

        XCTAssertFalse(settings.mainQueuePaused)
        model.setMainQueuePaused(true)
        XCTAssertTrue(settings.mainQueuePaused)
        XCTAssertTrue(AppSettings(defaults: defaults).mainQueuePaused)

        model.setMainQueuePaused(false)
        XCTAssertFalse(settings.mainQueuePaused)
    }

    func testQueueRestartWaitsForPausingWriterAndKeepsManuallyPausedTasksPaused() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MainQueueSchedulingTests-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let model = AppModel(storeDirectory: directory, settings: AppSettings(defaults: makeIsolatedDefaults()))
        for filename in ["active.zip", "manual.zip"] {
            try model.addDownload(
                urlString: "https://example.com/\(filename)",
                destination: directory.appendingPathComponent(filename),
                maximumParallelRequests: 1,
                expectedSHA256: nil,
                startImmediately: false
            )
        }
        let active = try XCTUnwrap(model.tasks.first { $0.filename == "active.zip" }?.id)
        let manual = try XCTUnwrap(model.tasks.first { $0.filename == "manual.zip" }?.id)
        model.update(active) { $0.status = .running }
        model.executions[active].task = Task {}

        model.setMainQueuePaused(true)
        model.setMainQueuePaused(false)
        XCTAssertEqual(model.task(with: active)?.status, .pausing)
        XCTAssertEqual(model.task(with: manual)?.status, .paused)

        // Hold the main queue stopped again so we can inspect the settled task without a network request.
        model.setMainQueuePaused(true)
        model.finish(active, error: IDMError.paused)
        XCTAssertEqual(model.task(with: active)?.status, .queued)
        XCTAssertEqual(model.task(with: manual)?.status, .paused)
    }
}
