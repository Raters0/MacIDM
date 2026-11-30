import Darwin
import Foundation

/// 记录并校验当前 Native Messaging Host 可执行文件在磁盘上的身份，
/// 用于识别 App 覆盖安装或更新后仍滞留内存的旧 `macidm-host` 进程。
public struct HostExecutableIdentity: Equatable, Sendable {
    public let launchPath: String
    public let initialCanonicalPath: String?
    public let initialDeviceID: Int32?
    public let initialInode: UInt64?

    public init(
        launchPath: String,
        initialCanonicalPath: String?,
        initialDeviceID: Int32?,
        initialInode: UInt64?
    ) {
        self.launchPath = launchPath
        self.initialCanonicalPath = initialCanonicalPath
        self.initialDeviceID = initialDeviceID
        self.initialInode = initialInode
    }

    /// 捕获启动时的清单路径、内核报告的进程路径以及文件 inode 身份。
    public static func captureCurrent(
        launchPath: String = CommandLine.arguments.first ?? ""
    ) -> HostExecutableIdentity {
        let normalizedLaunch =
            launchPath.isEmpty
            ? ""
            : URL(fileURLWithPath: launchPath).standardizedFileURL.path
        let runningPath = currentProcessExecutablePath() ?? normalizedLaunch
        let canonical = runningPath.isEmpty ? nil : canonicalPath(runningPath)
        let statTarget = canonical ?? runningPath
        let identity = statTarget.isEmpty ? nil : fileIdentity(atPath: statTarget)
        return HostExecutableIdentity(
            launchPath: normalizedLaunch,
            initialCanonicalPath: canonical,
            initialDeviceID: identity?.deviceID,
            initialInode: identity?.inode
        )
    }

    /// 判断当前进程的可执行文件是否已被移动、删除或在原启动路径上被替换。
    public func isReplacedOnDisk(
        currentRunningPathProvider: () -> String? = HostExecutableIdentity.currentProcessExecutablePath,
        canonicalPathResolver: (String) -> String? = HostExecutableIdentity.canonicalPath,
        fileIdentityProvider: (String) -> (deviceID: Int32, inode: UInt64)? = HostExecutableIdentity.fileIdentity
    ) -> Bool {
        guard let currentRunningPath = currentRunningPathProvider(), !currentRunningPath.isEmpty else {
            return initialCanonicalPath != nil
        }
        // 旧 bundle 被移走并删除后，realpath 会返回 nil。
        guard let currentCanonicalPath = canonicalPathResolver(currentRunningPath) else {
            return true
        }
        // 旧 bundle 被移入临时备份目录时，内核路径会偏离启动时的规范路径。
        if let initialCanonicalPath, currentCanonicalPath != initialCanonicalPath {
            return true
        }
        // 原清单路径若已指向不同 inode，说明已有新版二进制覆盖就位。
        if !launchPath.isEmpty,
            let initialDeviceID,
            let initialInode
        {
            guard let launchIdentity = fileIdentityProvider(launchPath) else { return true }
            return launchIdentity.deviceID != initialDeviceID || launchIdentity.inode != initialInode
        }
        return false
    }

    public static func currentProcessExecutablePath() -> String? {
        var pathBuffer = [CChar](repeating: 0, count: 4_096)
        guard proc_pidpath(getpid(), &pathBuffer, UInt32(pathBuffer.count)) > 0 else {
            return nil
        }
        return String(
            decoding: pathBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) },
            as: UTF8.self
        )
    }

    public static func canonicalPath(_ path: String) -> String? {
        path.withCString { pointer in
            guard let resolved = realpath(pointer, nil) else { return nil }
            defer { free(resolved) }
            return String(cString: resolved)
        }
    }

    public static func fileIdentity(atPath path: String) -> (deviceID: Int32, inode: UInt64)? {
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        return (deviceID: info.st_dev, inode: info.st_ino)
    }
}
