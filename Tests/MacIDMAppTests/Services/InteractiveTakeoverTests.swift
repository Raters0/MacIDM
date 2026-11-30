import Foundation
import IDMEngine
import MacIDMBridge
import XCTest

@testable import MacIDMApp

@MainActor
final class InteractiveTakeoverTests: XCTestCase {
    private let secret = Data(repeating: 9, count: 32)
    private let client = "chrome:interactive-fixture"

    private func fixture(
        probe: @escaping @Sendable (DownloadRequest) async throws -> ResourceInfo = { request in
            ResourceInfo(finalURL: request.url, size: 4096, supportsRange: false)
        }
    ) throws -> (AppModel, MessageRequest, URL) {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = AppModel(
            storeDirectory: directory.appendingPathComponent("state"),
            settings: AppSettings(defaults: makeIsolatedDefaults()),
            browserProbe: probe
        )
        model.newDownloadPresenter = { _ in }
        addTeardownBlock { @MainActor in
            model.shutdown()
            try? FileManager.default.removeItem(at: directory)
        }
        let request = MessageRequest(
            requestId: UUID().uuidString, idempotencyKey: "profile:download-42", type: "download.enqueue",
            payload: [
                "url": .string("https://example.test/file.zip"), "browserDownloadId": .number(42),
                "interactive": .bool(true), "totalBytes": .number(4096),
            ]
        )
        try MessageValidator.validate(request)
        return (model, request, directory)
    }

    func testConfirmationCreatesOnlyPendingTaskAndACKHonorsManualStart() async throws {
        let (model, request, directory) = try fixture()
        var presentationCount = 0
        model.newDownloadPresenter = { _ in presentationCount += 1 }
        let first = await model.handleBrowserBridgeRequest(request, clientID: client, secret: secret)
        XCTAssertEqual(first.type, "download.confirmationPending")
        XCTAssertTrue(model.tasks.isEmpty)
        let replay = await model.handleBrowserBridgeRequest(request, clientID: client, secret: secret)
        XCTAssertEqual(replay.type, "download.confirmationPending")
        XCTAssertEqual(presentationCount, 1)
        let draft = try XCTUnwrap(model.pendingDownloadDrafts.values.first)
        let prepared = try await model.prepareInteractiveTakeover(
            XCTUnwrap(draft.takeoverDraftID),
            request: DownloadRequest(
                url: XCTUnwrap(URL(string: "https://example.test/user-selected.zip")),
                destination: directory.appendingPathComponent("selected.zip")
            ),
            siteCredentialID: nil
        )
        try model.addDownload(
            urlString: "https://example.test/user-selected.zip",
            destination: directory.appendingPathComponent("selected.zip"),
            maximumParallelRequests: 2, expectedSHA256: nil, startImmediately: false,
            preparedTakeover: prepared
        )
        XCTAssertEqual(model.tasks.first?.status, .takeoverPending)
        XCTAssertTrue(model.executions.tasks.isEmpty)
        model.clearPendingDownloadDraft(draft)
        let ready = await model.handleBrowserBridgeRequest(request, clientID: client, secret: secret)
        XCTAssertEqual(ready.type, "download.readyForTakeover")
        let id = try XCTUnwrap(model.tasks.first?.id)
        XCTAssertEqual(model.transientSourceURLs[id]?.absoluteString, "https://example.test/user-selected.zip")
        let ack = MessageRequest(
            requestId: UUID().uuidString, idempotencyKey: "profile:download-42:cancel",
            type: "download.browserCancelled",
            payload: [
                "taskId": .string(id.uuidString), "browserDownloadId": .number(42),
                "takeoverToken": try XCTUnwrap(ready.payload?["takeoverToken"]),
            ]
        )
        let accepted = await model.handleBrowserBridgeRequest(ack, clientID: client, secret: secret)
        XCTAssertEqual(accepted.type, "download.accepted")
        XCTAssertEqual(model.task(with: id)?.status, .paused)
        XCTAssertTrue(model.executions.tasks.isEmpty)
        let duplicate = await model.handleBrowserBridgeRequest(request, clientID: client, secret: secret)
        XCTAssertEqual(duplicate.type, "download.readyForTakeover")
        XCTAssertEqual(model.tasks.count, 1)
    }

    func testClosedDraftAndAbandonedDraftCannotSubmitLate() async throws {
        for closeWindow in [true, false] {
            let (model, request, directory) = try fixture()
            _ = await model.handleBrowserBridgeRequest(request, clientID: client, secret: secret)
            let draft = try XCTUnwrap(model.pendingDownloadDrafts.values.first)
            if closeWindow {
                model.clearPendingDownloadDraft(draft)
            } else {
                let abandon = MessageRequest(
                    requestId: UUID().uuidString, idempotencyKey: "abandon", type: "download.abandon",
                    payload: [
                        "browserDownloadId": .number(42), "originalIdempotencyKey": .string(request.idempotencyKey),
                    ]
                )
                _ = await model.handleBrowserBridgeRequest(abandon, clientID: client, secret: secret)
            }
            do {
                _ = try await model.prepareInteractiveTakeover(
                    XCTUnwrap(draft.takeoverDraftID),
                    request: DownloadRequest(url: draft.url, destination: directory.appendingPathComponent("late.zip")),
                    siteCredentialID: nil
                )
                XCTFail("An abandoned browser download must not be eligible for submission")
            } catch BrowserTakeoverError.abandoned {
            }
            XCTAssertTrue(model.tasks.isEmpty)
            let response = await model.handleBrowserBridgeRequest(request, clientID: client, secret: secret)
            XCTAssertEqual(response.error?.code, "TAKEOVER_ABANDONED")
        }
    }

    func testProbe403WithKnownBrowserSizeHandsDownloadBackBeforeCancel() async throws {
        let (model, request, directory) = try fixture { request in
            XCTAssertEqual(request.url.absoluteString, "https://example.test/file.zip")
            XCTAssertEqual(request.requestContext?.referer, "https://example.test/article")
            throw IDMError.httpStatus(403)
        }
        let first = await model.handleBrowserBridgeRequest(request, clientID: client, secret: secret)
        XCTAssertEqual(first.type, "download.confirmationPending")
        let draft = try XCTUnwrap(model.pendingDownloadDrafts.values.first)
        XCTAssertEqual(draft.estimatedSize, 4096)

        do {
            _ = try await model.prepareInteractiveTakeover(
                XCTUnwrap(draft.takeoverDraftID),
                request: DownloadRequest(
                    url: draft.url, destination: directory.appendingPathComponent("file.zip"),
                    requestContext: DownloadRequestContext(referer: "https://example.test/article")
                ),
                siteCredentialID: nil
            )
            XCTFail("A forbidden resource must not become ready for takeover")
        } catch BrowserTakeoverError.resourceUnavailable {
        }

        let poll = await model.handleBrowserBridgeRequest(request, clientID: client, secret: secret)
        XCTAssertEqual(poll.error?.code, "TAKEOVER_ABANDONED")
        XCTAssertTrue(model.tasks.isEmpty)
        XCTAssertTrue(model.browserTakeovers.isEmpty)
        XCTAssertTrue(model.executions.tasks.isEmpty)
    }
}
