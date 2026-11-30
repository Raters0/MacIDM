import Foundation
import MacIDMBridge

private enum HostConfiguration {
    static let version = "1.0.5"
    static let expectedExtensionID = "obaipbnfoifafgcpekkfkapjifjgbjag"
    static let expectedOrigin = "chrome-extension://\(expectedExtensionID)/"
    static let clientInstanceID = "chrome:\(expectedExtensionID)"
}

@main
struct MacIDMHost {
    static func main() {
        // Chrome may close the native messaging pipes at any moment; writing
        // to a dead stdout would otherwise kill the Host with SIGPIPE instead
        // of surfacing the write error.
        signal(SIGPIPE, SIG_IGN)
        do {
            let arguments = Array(CommandLine.arguments.dropFirst())
            if arguments == ["--version"] {
                print("macidm-host \(HostConfiguration.version) protocol \(MacIDMProtocol.version)")
                return
            }
            try validateBrowserOrigin(arguments.first)
            try runNativeMessagingLoop()
        } catch {
            FileHandle.standardError.write(
                Data("macidm-host: \(safeDescription(error))\n".utf8)
            )
            Foundation.exit(EXIT_FAILURE)
        }
    }

    private struct ForwardOutcome {
        let response: MessageResponse
        let shouldExitAfterReply: Bool
    }

    private static func runNativeMessagingLoop() throws {
        let input = FileHandle.standardInput
        let output = FileHandle.standardOutput
        let executableIdentity = HostExecutableIdentity.captureCurrent()
        let appConnection = AppConnection(executableIdentity: executableIdentity)
        while let data = try NativeMessagingFraming.readMessage(from: input) {
            let outcome = forward(data, appConnection: appConnection)
            try NativeMessagingFraming.writeMessage(try MessageCodec.encode(outcome.response), to: output)
            if outcome.shouldExitAfterReply {
                // 自身二进制已被更新替换时主动退出，让 Chrome 在下次通信拉起新版 Host。
                break
            }
        }
    }

    private static func forward(_ data: Data, appConnection: AppConnection) -> ForwardOutcome {
        let exitAfterReply = { appConnection.executableIdentity.isReplacedOnDisk() }
        do {
            let request = try MessageCodec.decodeRequest(data)
            let response = try appConnection.send(request)
            return ForwardOutcome(response: response, shouldExitAfterReply: exitAfterReply())
        } catch BridgeError.protocolVersionMismatch {
            return ForwardOutcome(
                response: .failure(
                    requestId: MessageCodec.requestID(from: data),
                    code: "PROTOCOL_VERSION_MISMATCH",
                    retryable: false
                ),
                shouldExitAfterReply: exitAfterReply()
            )
        } catch BridgeError.connectionFailed, BridgeError.connectionClosed {
            return ForwardOutcome(
                response: .failure(
                    requestId: MessageCodec.requestID(from: data),
                    code: "APP_START_TIMEOUT",
                    retryable: true
                ),
                shouldExitAfterReply: exitAfterReply()
            )
        } catch {
            return ForwardOutcome(
                response: .failure(
                    requestId: MessageCodec.requestID(from: data),
                    code: error is DecodingError ? "INVALID_MESSAGE" : bridgeCode(for: error),
                    retryable: false
                ),
                shouldExitAfterReply: exitAfterReply()
            )
        }
    }

    private static func connectToApp(
        for request: MessageRequest,
        executableIdentity: HostExecutableIdentity
    ) throws -> UDSBridgeClient {
        guard !executableIdentity.isReplacedOnDisk() else {
            throw BridgeError.connectionFailed
        }
        let secret = try BridgeSecretStore().load(createIfMissing: true)
        let client = UDSBridgeClient(
            secret: secret,
            clientInstanceID: HostConfiguration.clientInstanceID
        )
        do {
            try client.connect()
            return client
        } catch let bridgeError as BridgeError {
            // 仅在套接字不可达（App 未运行）且未被禁止时按请求意图拉起 App；
            // 若 connect 已连上但握手被拒（connectionClosed / unauthenticatedClient），
            // 说明 App 已在运行，绝不能再执行 `open` 弹出主窗口。
            let quitIntentPresent = BridgeLaunchIntent.hasQuitIntent()
            let decision = BridgeLaunchIntent.launchDecision(
                for: request,
                quitIntentPresent: quitIntentPresent,
                connectionError: bridgeError,
                executableReplaced: executableIdentity.isReplacedOnDisk()
            )
            guard decision.shouldLaunch else { throw bridgeError }
            try launchDebugApp(background: decision.launchInBackground)
            var connected = false
            for _ in 0..<50 {
                usleep(100_000)
                guard !executableIdentity.isReplacedOnDisk() else {
                    throw BridgeError.connectionFailed
                }
                do {
                    try client.connect()
                    connected = true
                    break
                } catch BridgeError.connectionFailed {
                    continue
                }
            }
            guard connected else { throw BridgeError.connectionFailed }
            return client
        }
    }

    private static func validateBrowserOrigin(_ origin: String?) throws {
        guard origin == HostConfiguration.expectedOrigin else {
            throw BridgeError.unauthenticatedClient
        }
    }

    private static func launchDebugApp(background: Bool) throws {
        let executable = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        let appURL: URL
        if executable.path.contains(".app/Contents/MacOS/") {
            appURL = executable.deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
        } else {
            appURL = executable.deletingLastPathComponent().appendingPathComponent("MacIDM.app")
        }
        guard FileManager.default.fileExists(atPath: appURL.path) else {
            throw BridgeError.connectionFailed
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        // 用户主动动作允许正常激活以聚焦确认弹窗；后台探测冷启动使用 -g 避免抢焦点或弹主窗口。
        process.arguments = background ? ["-g", appURL.path] : [appURL.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw BridgeError.connectionFailed }
    }

    private static func bridgeCode(for error: Error) -> String {
        switch error {
        case BridgeError.keychainFailure, BridgeError.unauthenticatedClient: "UNAUTHENTICATED_CLIENT"
        case BridgeError.messageTooLarge: "MESSAGE_TOO_LARGE"
        case BridgeError.protocolVersionMismatch: "PROTOCOL_VERSION_MISMATCH"
        case BridgeError.connectionFailed, BridgeError.connectionClosed: "APP_START_TIMEOUT"
        default: "INVALID_MESSAGE"
        }
    }

    private static func safeDescription(_ error: Error) -> String {
        switch error {
        case BridgeError.unauthenticatedClient: "browser origin was rejected"
        case BridgeError.connectionFailed: "MacIDM App bridge is unavailable"
        default: bridgeCode(for: error)
        }
    }

    private final class AppConnection {
        let executableIdentity: HostExecutableIdentity
        private var client: UDSBridgeClient?

        init(executableIdentity: HostExecutableIdentity) {
            self.executableIdentity = executableIdentity
        }

        func send(_ request: MessageRequest) throws -> MessageResponse {
            if executableIdentity.isReplacedOnDisk() {
                client?.close()
                client = nil
                throw BridgeError.connectionFailed
            }
            if client == nil {
                client = try MacIDMHost.connectToApp(
                    for: request,
                    executableIdentity: executableIdentity
                )
            }
            do {
                return try client!.send(request)
            } catch {
                client?.close()
                client = nil
                guard shouldReconnect(after: error) else { throw error }
                client = try MacIDMHost.connectToApp(
                    for: request,
                    executableIdentity: executableIdentity
                )
                return try client!.send(request)
            }
        }

        private func shouldReconnect(after error: Error) -> Bool {
            switch error {
            case BridgeError.connectionFailed, BridgeError.connectionClosed, BridgeError.ioFailure:
                return true
            default:
                return false
            }
        }
    }
}
