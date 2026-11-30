import XCTest

@testable import MacIDMApp

final class RichTaskRowPresentationTests: XCTestCase {
    func testFormatBadgeUsesUppercaseExtensionOrFallsBackToCategory() {
        let video = makeTask(destination: "/tmp/video.mp4")
        XCTAssertEqual(RichTaskRowPresentation.formatBadge(for: video), "MP4")
        XCTAssertEqual(
            RichTaskRowPresentation.formatBadge(for: video, redacted: true),
            video.category.title
        )

        let noExt = makeTask(destination: "/tmp/README")
        XCTAssertEqual(RichTaskRowPresentation.formatBadge(for: noExt), noExt.category.title)
    }

    func testInlineActionsMatchTaskLifecycleStatus() {
        let running = makeTask(status: .running)
        XCTAssertEqual(
            RichTaskRowPresentation.inlineActions(
                for: running, status: .running, fileMissing: false),
            [.pause, .cancel, .more]
        )

        let paused = makeTask(status: .paused)
        XCTAssertEqual(
            RichTaskRowPresentation.inlineActions(
                for: paused, status: .paused, fileMissing: false),
            [.resume, .cancel, .more]
        )

        let failed = makeTask(status: .failed)
        XCTAssertEqual(
            RichTaskRowPresentation.inlineActions(
                for: failed, status: .failed, fileMissing: false),
            [.resume, .more]
        )

        let completed = makeTask(status: .completed)
        XCTAssertEqual(
            RichTaskRowPresentation.inlineActions(
                for: completed, status: .completed, fileMissing: false),
            [.revealInFinder, .more]
        )
        XCTAssertEqual(
            RichTaskRowPresentation.inlineActions(
                for: completed, status: .completed, fileMissing: true),
            [.more]
        )
    }

    func testCLIManagedRowExposesOnlyReadOnlyMoreMenu() {
        var cliTask = makeTask(status: .running)
        cliTask.browserSubmissionType = "cli"
        XCTAssertEqual(
            RichTaskRowPresentation.inlineActions(
                for: cliTask, status: .running, fileMissing: false),
            [.more]
        )
    }

    private func makeTask(
        destination: String = "/tmp/sample.mp4",
        status: AppTaskStatus = .running
    ) -> AppTask {
        AppTask(
            id: UUID(),
            sourceURL: "https://example.com/sample.mp4",
            destinationPath: destination,
            maximumParallelRequests: 4,
            expectedSHA256: nil,
            browserClientID: nil,
            browserSubmissionType: nil,
            browserSubmissionKey: nil,
            createdAt: Date(),
            updatedAt: Date(),
            status: status,
            receivedBytes: 512,
            totalBytes: 1_024,
            bytesPerSecond: 128,
            speedHistory: [],
            sha256: nil,
            verification: nil,
            errorCode: nil,
            errorMessage: nil,
            segments: []
        )
    }
}
