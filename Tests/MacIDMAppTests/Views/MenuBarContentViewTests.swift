import AppKit
import SwiftUI
import XCTest

@testable import MacIDMApp

@MainActor
final class MenuBarContentViewTests: XCTestCase {
    func testPanelTasksOnlyIncludeActiveAndQueuedTasks() {
        let date = Date(timeIntervalSince1970: 1_000)
        let running = makeTask(status: .running, createdAt: date.addingTimeInterval(10))
        let queued = makeTask(status: .queued, createdAt: date.addingTimeInterval(20))
        let paused = makeTask(status: .paused, createdAt: date.addingTimeInterval(30))
        let failed = makeTask(status: .failed, createdAt: date.addingTimeInterval(40))
        let completed = makeTask(status: .completed, createdAt: date.addingTimeInterval(50))
        let cancelled = makeTask(status: .cancelled, createdAt: date.addingTimeInterval(60))

        let result = MenuBarContentView.tasksForPanel(
            from: [completed, cancelled, paused, running, failed, queued]
        )

        XCTAssertEqual(result.map(\.id), [running.id, queued.id])
    }

    func testPanelTasksPrioritizeActiveTasksThenNewestAndStopAtThree() {
        let date = Date(timeIntervalSince1970: 2_000)
        let olderRunning = makeTask(status: .running, createdAt: date.addingTimeInterval(10))
        let newerRunning = makeTask(status: .verifying, createdAt: date.addingTimeInterval(20))
        let olderQueued = makeTask(status: .queued, createdAt: date.addingTimeInterval(30))
        let newerQueued = makeTask(status: .queued, createdAt: date.addingTimeInterval(40))
        let paused = makeTask(status: .paused, createdAt: date.addingTimeInterval(50))
        let failed = makeTask(status: .failed, createdAt: date.addingTimeInterval(60))

        let result = MenuBarContentView.tasksForPanel(
            from: [olderRunning, paused, failed, newerQueued, olderQueued, newerRunning]
        )

        XCTAssertEqual(result.map(\.id), [newerRunning.id, olderRunning.id, newerQueued.id])
    }

    func testCompactBridgeStatusLabelsAreDistinctAndConcise() {
        let labels = [
            BrowserBridgeStatus.stopped.compactTitle,
            BrowserBridgeStatus.listening.compactTitle,
            BrowserBridgeStatus.connected.compactTitle,
            BrowserBridgeStatus.failed("boom").compactTitle,
        ]

        XCTAssertEqual(Set(labels).count, 4)
        XCTAssertTrue(labels.allSatisfy { !$0.contains("接管：") })
    }

    func testBridgeDotIsGreenOnlyWhenConnected() {
        XCTAssertEqual(MenuBarContentView.bridgeIndicatorTone(for: .connected), .connected)
        XCTAssertEqual(
            MenuBarContentView.bridgeIndicatorTone(for: .listening), .waiting,
            "待连接不是已连接，不能显示绿色"
        )
        XCTAssertEqual(MenuBarContentView.bridgeIndicatorTone(for: .stopped), .problem)
        XCTAssertEqual(MenuBarContentView.bridgeIndicatorTone(for: .failed("boom")), .problem)
    }

    func testResumeActionPrefersPausedTasksAndNeverMixesFailedOnes() {
        let date = Date(timeIntervalSince1970: 3_000)
        let paused = makeTask(status: .paused, createdAt: date)
        let failed = makeTask(status: .failed, createdAt: date)
        let restart = makeTask(status: .needsRestart, createdAt: date)

        let mixed = [paused, failed, restart]
        XCTAssertEqual(MenuBarContentView.resumeAction(for: mixed), .resumePaused)
        XCTAssertEqual(
            MenuBarContentView.taskIDs(for: .resumePaused, in: mixed), [paused.id],
            "继续全部只作用于已暂停任务"
        )
    }

    func testResumeActionOffersRetryOnlyWhenNothingIsPaused() {
        let date = Date(timeIntervalSince1970: 4_000)
        let failed = makeTask(status: .failed, createdAt: date)
        let storage = makeTask(status: .storageError, createdAt: date)
        let completed = makeTask(status: .completed, createdAt: date)

        let tasks = [failed, storage, completed]
        XCTAssertEqual(MenuBarContentView.resumeAction(for: tasks), .retryFailed)
        XCTAssertEqual(MenuBarContentView.taskIDs(for: .retryFailed, in: tasks), [failed.id, storage.id])
    }

    func testResumeActionIsUnavailableWithoutPausedOrRetryableTasks() {
        let date = Date(timeIntervalSince1970: 5_000)
        let tasks = [
            makeTask(status: .running, createdAt: date),
            makeTask(status: .queued, createdAt: date),
            makeTask(status: .completed, createdAt: date),
        ]
        XCTAssertEqual(MenuBarContentView.resumeAction(for: tasks), .unavailable)
        XCTAssertEqual(MenuBarContentView.resumeAction(for: []), .unavailable)
        XCTAssertTrue(MenuBarContentView.taskIDs(for: .unavailable, in: tasks).isEmpty)
    }

    func testResumeActionIgnoresCLIManagedTasks() {
        let date = Date(timeIntervalSince1970: 6_000)
        var cliPaused = makeTask(status: .paused, createdAt: date)
        cliPaused.browserSubmissionType = "cli"
        XCTAssertTrue(cliPaused.isCLIManaged)
        XCTAssertEqual(MenuBarContentView.resumeAction(for: [cliPaused]), .unavailable)
    }

    /// Panel rows only ever hold active or queued tasks: a waiting (queued)
    /// row gets a status pill, while in-flight rows keep plain status text
    /// next to their progress bar.
    func testPanelRowStatusesUsePillOnlyWhileWaiting() {
        XCTAssertTrue(StatusPillPresentation.showsPill(for: .queued))
        for status: AppTaskStatus in [.probing, .running, .verifying] {
            XCTAssertFalse(StatusPillPresentation.showsPill(for: status), "\(status) 应保持纯文字状态")
        }
    }

    func testPanelWindowTracksContentHeightAndRepairsAnOversizedFrame() async {
        let initialFrame = NSRect(x: 100, y: 100, width: 340, height: 460)
        let window = VisiblePanelTestWindow(
            contentRect: initialFrame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: panelInsideTallerContainer(height: 290))
        hosting.sizingOptions = .intrinsicContentSize
        window.contentView = hosting

        await layoutPanel(hosting)
        XCTAssertEqual(hosting.fittingSize.height, 460)
        XCTAssertEqual(window.frame, NSRect(x: 100, y: 270, width: 340, height: 290))

        // Simulate AppKit restoring a larger frame while the panel is open.
        window.setFrame(initialFrame, display: false)
        XCTAssertEqual(window.frame, initialFrame)
        await layoutPanel(hosting)
        XCTAssertEqual(window.frame, NSRect(x: 100, y: 270, width: 340, height: 290))

        for height in [380.0, 290.0] {
            hosting.rootView = panelInsideTallerContainer(height: height)
            await layoutPanel(hosting)
            XCTAssertEqual(window.frame.size.height, height)
            XCTAssertEqual(window.frame.maxY, initialFrame.maxY)
        }
    }

    private func panelInsideTallerContainer(height: CGFloat) -> some View {
        Color.clear
            .frame(width: 340, height: height)
            .fixedSize(horizontal: false, vertical: true)
            .background(MenuBarPanelWindowConfigurator())
            .frame(width: 340, height: 460)
    }

    private func layoutPanel(_ hosting: NSView) async {
        hosting.layoutSubtreeIfNeeded()
        await withCheckedContinuation { continuation in
            DispatchQueue.main.async { continuation.resume() }
        }
    }

    private func makeTask(status: AppTaskStatus, createdAt: Date) -> AppTask {
        let id = UUID()
        return AppTask(
            id: id,
            sourceURL: "https://example.com/\(id.uuidString).zip",
            destinationPath: "/tmp/\(id.uuidString).zip",
            maximumParallelRequests: 4,
            expectedSHA256: nil,
            browserClientID: nil,
            browserSubmissionType: nil,
            browserSubmissionKey: nil,
            createdAt: createdAt,
            updatedAt: createdAt,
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

// Exercise the AppKit frame and SwiftUI layout without ordering a test window onscreen.
private final class VisiblePanelTestWindow: NSWindow {
    override var isVisible: Bool { true }
}
