import Foundation
import XCTest

@testable import MacIDMBridge

/// 验证 HostExecutableIdentity 能正确识别旧 `macidm-host` 二进制被移动、删除或替换的状态。
final class HostExecutableIdentityTests: XCTestCase {
    func testUnchangedExecutableIsNotMarkedReplaced() throws {
        let runningPath = try XCTUnwrap(HostExecutableIdentity.currentProcessExecutablePath())
        let identity = HostExecutableIdentity.captureCurrent(launchPath: runningPath)
        // 当前运行进程与 launchPath 一致且未被移动或替换时，必须判定为未替换。
        XCTAssertFalse(identity.isReplacedOnDisk())
    }

    func testMovedAndDeletedRunningBinaryIsDetectedAsReplaced() throws {
        let directory = temporaryDirectory(prefix: "midm-host-deleted")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let binary = directory.appendingPathComponent("macidm-host")
        try Data("v1".utf8).write(to: binary)
        let statInfo = try XCTUnwrap(HostExecutableIdentity.fileIdentity(atPath: binary.path))
        let canonical = try XCTUnwrap(HostExecutableIdentity.canonicalPath(binary.path))

        let identity = HostExecutableIdentity(
            launchPath: binary.path,
            initialCanonicalPath: canonical,
            initialDeviceID: statInfo.deviceID,
            initialInode: statInfo.inode
        )

        // 模拟安装脚本把旧 bundle 移入临时目录并删除后，内核报告路径指向不存在的位置。
        let deletedBackupPath = directory.appendingPathComponent(".macidm-install.XXXXXX/previous/macidm-host").path
        XCTAssertTrue(
            identity.isReplacedOnDisk(currentRunningPathProvider: { deletedBackupPath })
        )
    }

    func testMovedBundleBeforeDeletionIsDetectedAsReplaced() throws {
        let directory = temporaryDirectory(prefix: "midm-host-moved")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let original = directory.appendingPathComponent("MacIDM.app/macidm-host")
        let moved = directory.appendingPathComponent(".macidm-install.XXXXXX/previous/macidm-host")
        try FileManager.default.createDirectory(
            at: original.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(
            at: moved.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("v1".utf8).write(to: original)
        try Data("v1".utf8).write(to: moved)

        let statInfo = try XCTUnwrap(HostExecutableIdentity.fileIdentity(atPath: original.path))
        let canonicalOriginal = try XCTUnwrap(HostExecutableIdentity.canonicalPath(original.path))
        let identity = HostExecutableIdentity(
            launchPath: original.path,
            initialCanonicalPath: canonicalOriginal,
            initialDeviceID: statInfo.deviceID,
            initialInode: statInfo.inode
        )

        XCTAssertTrue(
            identity.isReplacedOnDisk(currentRunningPathProvider: { moved.path })
        )
    }

    func testNewInodeAtLaunchPathIsDetectedAsReplaced() throws {
        let directory = temporaryDirectory(prefix: "midm-host-inode")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let launchURL = directory.appendingPathComponent("macidm-host")
        let backupURL = directory.appendingPathComponent("macidm-host-running-v1")
        let replacementURL = directory.appendingPathComponent("macidm-host-v2")
        try Data("v1".utf8).write(to: backupURL)
        try Data("v2".utf8).write(to: replacementURL)
        try FileManager.default.linkItem(at: backupURL, to: launchURL)

        let statInfo = try XCTUnwrap(HostExecutableIdentity.fileIdentity(atPath: backupURL.path))
        let canonicalBackup = try XCTUnwrap(HostExecutableIdentity.canonicalPath(backupURL.path))
        let identity = HostExecutableIdentity(
            launchPath: launchURL.path,
            initialCanonicalPath: canonicalBackup,
            initialDeviceID: statInfo.deviceID,
            initialInode: statInfo.inode
        )

        XCTAssertFalse(identity.isReplacedOnDisk(currentRunningPathProvider: { backupURL.path }))

        // 原启动路径被新版本文件原子替换后，inode 发生变化。
        _ = try FileManager.default.replaceItemAt(launchURL, withItemAt: replacementURL)
        XCTAssertTrue(identity.isReplacedOnDisk(currentRunningPathProvider: { backupURL.path }))
    }

    private func temporaryDirectory(prefix: String) -> URL {
        URL(fileURLWithPath: "/tmp", isDirectory: true)
            .appendingPathComponent("\(prefix)-\(UUID().uuidString.prefix(8))", isDirectory: true)
    }
}
