import Foundation
import XCTest

@testable import MacIDMApp

/// Idle system sleep and App Nap are blocked only while an App-owned task is
/// actively transferring or processing, with exactly one activity token.
@MainActor
final class TransferActivityAssertionTests: XCTestCase {
    func testOnlyActiveStatusesKeepTheSystemAwake() {
        let holding = Set(AppTaskStatus.allCases.filter(TransferActivityAssertion.keepsSystemAwake))
        XCTAssertEqual(holding, [.probing, .running, .pausing, .cancelling, .verifying])
        for status: AppTaskStatus in [.queued, .paused, .failed, .completed, .needsRestart, .takeoverPending] {
            XCTAssertFalse(TransferActivityAssertion.keepsSystemAwake(status), "\(status) 不应阻止休眠")
        }
    }

    func testDecisionIgnoresQueuedOnlyAndCLIManagedTasks() {
        XCTAssertFalse(TransferActivityAssertion.shouldHold(for: []))
        let idle = [makeTask(status: .queued), makeTask(status: .paused), makeTask(status: .completed)]
        XCTAssertFalse(TransferActivityAssertion.shouldHold(for: idle))
        XCTAssertFalse(
            TransferActivityAssertion.shouldHold(for: [makeTask(status: .running, submissionType: "cli")]),
            "CLI 镜像任务由 CLI 进程执行"
        )
        XCTAssertTrue(TransferActivityAssertion.shouldHold(for: idle + [makeTask(status: .running)]))
    }

    func testHoldsExactlyOneTokenAcrossRepeatedTransitions() {
        var begun: [ProcessInfo.ActivityOptions] = []
        var ended: [ObjectIdentifier] = []
        var issued: [NSObject] = []
        let assertion = TransferActivityAssertion(
            beginActivity: { options, _ in
                begun.append(options)
                let token = NSObject()
                issued.append(token)
                return token
            },
            endActivity: { token in
                ended.append(ObjectIdentifier(token))
            }
        )

        assertion.update(hasActiveTransfers: false)
        XCTAssertTrue(begun.isEmpty)
        XCTAssertTrue(ended.isEmpty)

        assertion.update(hasActiveTransfers: true)
        assertion.update(hasActiveTransfers: true)
        XCTAssertEqual(begun.count, 1, "重复的活动状态不得再申请令牌")
        XCTAssertTrue(assertion.isHolding)
        XCTAssertTrue(begun[0].contains(.idleSystemSleepDisabled))
        XCTAssertTrue(begun[0].contains(.userInitiated))
        XCTAssertFalse(begun[0].contains(.idleDisplaySleepDisabled), "不阻止显示器休眠")

        assertion.update(hasActiveTransfers: false)
        assertion.update(hasActiveTransfers: false)
        XCTAssertEqual(ended, [ObjectIdentifier(issued[0])])
        XCTAssertFalse(assertion.isHolding)

        assertion.update(hasActiveTransfers: true)
        assertion.update(hasActiveTransfers: false)
        XCTAssertEqual(begun.count, 2)
        XCTAssertEqual(ended, issued.map { ObjectIdentifier($0) })
    }

    func testSettingGatesTheDecision() {
        XCTAssertTrue(TransferActivityAssertion.shouldHold(hasActiveTransfers: true, enabled: true))
        XCTAssertFalse(
            TransferActivityAssertion.shouldHold(hasActiveTransfers: true, enabled: false),
            "关闭设置后即使有活动任务也不得阻止休眠"
        )
        XCTAssertFalse(TransferActivityAssertion.shouldHold(hasActiveTransfers: false, enabled: true))
        XCTAssertFalse(TransferActivityAssertion.shouldHold(hasActiveTransfers: false, enabled: false))
    }

    func testSettingDefaultsOnAndPersists() {
        let defaults = makeIsolatedDefaults()
        XCTAssertTrue(AppSettings(defaults: defaults).preventSleepDuringTransfers, "默认开启")
        AppSettings(defaults: defaults).preventSleepDuringTransfers = false
        XCTAssertFalse(AppSettings(defaults: defaults).preventSleepDuringTransfers)
    }

    /// Production wiring: the AppModel subscription must release the token as
    /// soon as the setting is turned off and re-acquire it when turned back on
    /// while a task is still active, without waiting for a task change.
    func testTogglingTheSettingReleasesAndReacquiresImmediately() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacIDMSleepSetting-\(UUID().uuidString)", isDirectory: true)
        let settings = AppSettings(defaults: makeIsolatedDefaults())
        let model = AppModel(storeDirectory: directory, settings: settings)
        addTeardownBlock { @MainActor in
            model.shutdown()
            try? FileManager.default.removeItem(at: directory)
        }
        XCTAssertFalse(model.transferActivityAssertion.isHolding)

        model.tasks = [makeTask(status: .running)]
        XCTAssertTrue(model.transferActivityAssertion.isHolding)

        settings.preventSleepDuringTransfers = false
        XCTAssertFalse(model.transferActivityAssertion.isHolding, "关闭后立即释放")

        settings.preventSleepDuringTransfers = true
        XCTAssertTrue(model.transferActivityAssertion.isHolding, "下载中重新开启立即申请")

        model.tasks = []
        XCTAssertFalse(model.transferActivityAssertion.isHolding)
    }

    private func makeTask(status: AppTaskStatus, submissionType: String? = nil) -> AppTask {
        AppTask(
            id: UUID(),
            sourceURL: "https://example.com/file.zip",
            destinationPath: "/tmp/file.zip",
            maximumParallelRequests: 8,
            expectedSHA256: nil,
            browserClientID: nil,
            browserSubmissionType: submissionType,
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
