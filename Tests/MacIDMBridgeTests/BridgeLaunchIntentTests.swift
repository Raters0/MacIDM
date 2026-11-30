import Foundation
import XCTest

@testable import MacIDMBridge

/// Covers the quit-intent marker that stops the Native Messaging Host from
/// resurrecting an App the user deliberately closed, plus the pure launch /
/// user-intent decisions the Host relies on.
final class BridgeLaunchIntentTests: XCTestCase {
    func testRecordThenReadQuitIntentRoundTrips() throws {
        let directory = temporaryDirectory(prefix: "midm-quit-intent")
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertFalse(BridgeLaunchIntent.hasQuitIntent(in: directory))

        let quitDate = Date(timeIntervalSince1970: 1_700_000_000)
        BridgeLaunchIntent.recordQuitIntent(pid: 4242, now: quitDate, in: directory)

        XCTAssertTrue(BridgeLaunchIntent.hasQuitIntent(in: directory))
        let marker = try XCTUnwrap(BridgeLaunchIntent.quitIntent(in: directory))
        XCTAssertEqual(marker.pid, 4242)
        XCTAssertEqual(marker.quitAt, quitDate.timeIntervalSince1970, accuracy: 0.001)
    }

    func testClearQuitIntentRemovesMarker() throws {
        let directory = temporaryDirectory(prefix: "midm-quit-clear")
        defer { try? FileManager.default.removeItem(at: directory) }

        BridgeLaunchIntent.recordQuitIntent(in: directory)
        XCTAssertTrue(BridgeLaunchIntent.hasQuitIntent(in: directory))

        BridgeLaunchIntent.clearQuitIntent(in: directory)
        XCTAssertFalse(BridgeLaunchIntent.hasQuitIntent(in: directory))
        // Clearing an absent marker is a no-op, never a crash.
        BridgeLaunchIntent.clearQuitIntent(in: directory)
        XCTAssertFalse(BridgeLaunchIntent.hasQuitIntent(in: directory))
    }

    func testCorruptMarkerIsTreatedAsAbsent() throws {
        let directory = temporaryDirectory(prefix: "midm-quit-corrupt")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true)

        let url = BridgeLaunchIntent.markerURL(in: directory)
        try Data("not-json".utf8).write(to: url)

        // A garbled marker must never wedge the Host into refusing launches.
        XCTAssertFalse(BridgeLaunchIntent.hasQuitIntent(in: directory))
        XCTAssertNil(BridgeLaunchIntent.quitIntent(in: directory))
    }

    func testMarkerFileIsOwnerOnly() throws {
        let directory = temporaryDirectory(prefix: "midm-quit-perm")
        defer { try? FileManager.default.removeItem(at: directory) }

        BridgeLaunchIntent.recordQuitIntent(in: directory)
        let url = BridgeLaunchIntent.markerURL(in: directory)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let permissions = try XCTUnwrap(attributes[.posixPermissions] as? NSNumber)
        XCTAssertEqual(permissions.intValue, 0o600)
    }

    func testShouldRelaunchDecisionTable() {
        // No marker: cold start / crash keeps the original relaunch behavior.
        XCTAssertTrue(
            BridgeLaunchIntent.shouldRelaunchApp(quitIntentPresent: false, requestUserInitiated: false))
        XCTAssertTrue(
            BridgeLaunchIntent.shouldRelaunchApp(quitIntentPresent: false, requestUserInitiated: true))
        // Marker + background traffic: the user quit on purpose — stay closed.
        XCTAssertFalse(
            BridgeLaunchIntent.shouldRelaunchApp(quitIntentPresent: true, requestUserInitiated: false))
        // Marker + explicit user action: wake the App again.
        XCTAssertTrue(
            BridgeLaunchIntent.shouldRelaunchApp(quitIntentPresent: true, requestUserInitiated: true))
    }

    func testUserInitiatedClassificationByType() {
        XCTAssertTrue(BridgeLaunchIntent.isUserInitiatedRequest(request(type: "app.activate")))
        XCTAssertTrue(BridgeLaunchIntent.isUserInitiatedRequest(request(type: "download.create")))
        XCTAssertTrue(BridgeLaunchIntent.isUserInitiatedRequest(request(type: "download.enqueue")))
        // Confirmation-poll retries are background traffic and must not wake
        // a deliberately quit App; only the first enqueue is user-driven.
        XCTAssertFalse(
            BridgeLaunchIntent.isUserInitiatedRequest(
                request(type: "download.enqueue", payload: ["poll": .bool(true)])))
        XCTAssertTrue(
            BridgeLaunchIntent.isUserInitiatedRequest(
                request(type: "download.enqueue", payload: ["poll": .bool(false)])))

        // Inspection defers to the explicit flag: manual parse wakes, an
        // automatic page parse does not.
        XCTAssertTrue(
            BridgeLaunchIntent.isUserInitiatedRequest(
                request(type: "media.inspect", payload: ["userInitiated": .bool(true)])))
        XCTAssertFalse(
            BridgeLaunchIntent.isUserInitiatedRequest(
                request(type: "media.inspect", payload: ["userInitiated": .bool(false)])))
        XCTAssertFalse(BridgeLaunchIntent.isUserInitiatedRequest(request(type: "media.inspect")))

        // Background status probing and takeover bookkeeping never wake a
        // deliberately quit App.
        XCTAssertFalse(BridgeLaunchIntent.isUserInitiatedRequest(request(type: "ping")))
        XCTAssertFalse(BridgeLaunchIntent.isUserInitiatedRequest(request(type: "download.abandon")))
        XCTAssertFalse(
            BridgeLaunchIntent.isUserInitiatedRequest(request(type: "download.browserCancelled")))
    }

    func testLaunchDecisionNeverLaunchesWhenHandshakeRejectedOrHostReplaced() {
        let activate = request(type: "app.activate")
        let enqueue = request(type: "download.enqueue")
        let abandon = request(type: "download.abandon")
        let ping = request(type: "ping")

        // 握手被拒（connectionClosed / unauthenticatedClient）代表 App 已在监听，绝不能再 open。
        XCTAssertFalse(
            BridgeLaunchIntent.launchDecision(
                for: activate,
                quitIntentPresent: false,
                connectionError: .connectionClosed,
                executableReplaced: false
            ).shouldLaunch
        )
        XCTAssertFalse(
            BridgeLaunchIntent.launchDecision(
                for: enqueue,
                quitIntentPresent: false,
                connectionError: .unauthenticatedClient,
                executableReplaced: false
            ).shouldLaunch
        )

        // 宿主二进制已被覆盖替换时，无论什么请求都绝不能拉起 App。
        XCTAssertFalse(
            BridgeLaunchIntent.launchDecision(
                for: enqueue,
                quitIntentPresent: false,
                connectionError: .connectionFailed,
                executableReplaced: true
            ).shouldLaunch
        )

        // download.abandon 在 App 未运行时绝不应拉起或弹出 App。
        XCTAssertFalse(
            BridgeLaunchIntent.launchDecision(
                for: abandon,
                quitIntentPresent: false,
                connectionError: .connectionFailed,
                executableReplaced: false
            ).shouldLaunch
        )

        // 冷启动背景 ping 允许拉起但必须后台启动（-g），不得弹出主窗口。
        let pingColdStart = BridgeLaunchIntent.launchDecision(
            for: ping,
            quitIntentPresent: false,
            connectionError: .connectionFailed,
            executableReplaced: false
        )
        XCTAssertTrue(pingColdStart.shouldLaunch)
        XCTAssertTrue(pingColdStart.launchInBackground)

        // 明确退出标记存在时，背景 ping 保持抑制。
        XCTAssertFalse(
            BridgeLaunchIntent.launchDecision(
                for: ping,
                quitIntentPresent: true,
                connectionError: .connectionFailed,
                executableReplaced: false
            ).shouldLaunch
        )

        // 用户主动动作需要聚焦前端窗口。
        let enqueueDecision = BridgeLaunchIntent.launchDecision(
            for: enqueue,
            quitIntentPresent: true,
            connectionError: .connectionFailed,
            executableReplaced: false
        )
        XCTAssertTrue(enqueueDecision.shouldLaunch)
        XCTAssertFalse(enqueueDecision.launchInBackground)
    }

    private func request(
        type: String,
        payload: [String: JSONValue] = [:]
    ) -> MessageRequest {
        MessageRequest(
            requestId: UUID().uuidString,
            idempotencyKey: "test:\(type)",
            type: type,
            payload: payload
        )
    }

    private func temporaryDirectory(prefix: String) -> URL {
        URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("\(prefix)-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }
}
