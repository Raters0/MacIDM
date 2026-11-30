import IDMEngine
import XCTest

@testable import MacIDMApp

@MainActor
final class SiteCredentialAgentTests: XCTestCase {
    private final class FakeSecrets: SiteCredentialSecretStoring, @unchecked Sendable {
        var values: [String: String] = [:]

        func save(username: String, password: String) throws {
            values[username] = password
        }

        func loadPassword(username: String) -> String? {
            values[username]
        }

        func delete(username: String) {
            values.removeValue(forKey: username)
        }
    }

    private final class ProbeCapture: @unchecked Sendable {
        var authorization: String?
    }

    private func makeFixture() throws -> (AppModel, SiteCredential, ProbeCapture, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiteCredentialAgentTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let secrets = FakeSecrets()
        let store = SiteCredentialStore(
            directory: directory.appendingPathComponent("state"),
            secrets: secrets
        )
        let credential = try store.save(
            host: "example.com",
            directoryPath: "/private",
            username: "agent",
            password: "secret"
        )
        let capture = ProbeCapture()
        let model = AppModel(
            storeDirectory: directory.appendingPathComponent("state"),
            settings: AppSettings(defaults: makeIsolatedDefaults()),
            browserProbe: { request in
                capture.authorization = request.requestContext?.authorization
                return ResourceInfo(
                    finalURL: URL(string: "https://cdn.example.net/report.zip")!,
                    size: 1,
                    supportsRange: false,
                    mimeType: "application/zip",
                    suggestedFilename: "report.zip"
                )
            },
            siteCredentialStore: store
        )
        return (model, credential, capture, directory)
    }

    func testAgentUsesCredentialForProbeButDoesNotRetainBasicHeader() async throws {
        let (model, credential, capture, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let response = await model.handleAgentCommand(
            .addDownload(
                url: "https://example.com/private/report.zip",
                filename: nil,
                directory: directory.path,
                start: false,
                parallel: nil,
                siteCredentialID: credential.id.uuidString
            )
        )

        XCTAssertTrue(response.ok, response.message ?? "")
        let task = try XCTUnwrap(model.tasks.first)
        XCTAssertEqual(task.siteCredentialID, credential.id)
        XCTAssertEqual(
            capture.authorization,
            "Basic " + Data("agent:secret".utf8).base64EncodedString()
        )
        XCTAssertNil(model.transientRequestContexts[task.id])
        let persisted = try String(
            contentsOf: directory.appendingPathComponent("state/site-credentials.json"),
            encoding: .utf8
        )
        XCTAssertFalse(persisted.contains("secret"))
    }

    func testProtectedDirectDownloadKeepsOriginalURLAfterProbeRedirect() async throws {
        let (model, credential, capture, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = "https://example.com/private/export"
        let options = try await model.resolveDownloadOptions(urlString: original, siteCredentialID: credential.id)

        XCTAssertNotNil(capture.authorization)
        XCTAssertEqual(options.first?.url.absoluteString, original)
        XCTAssertEqual(options.first?.filename, "report.zip")
    }

    func testAgentRejectsUnknownOrMismatchedCredentialWithoutCreatingTask() async throws {
        let (model, _, _, directory) = try makeFixture()
        defer { try? FileManager.default.removeItem(at: directory) }
        let response = await model.handleAgentCommand(
            .addDownload(
                url: "https://example.com/public/report.zip",
                filename: nil,
                directory: directory.path,
                start: false,
                parallel: nil,
                siteCredentialID: UUID().uuidString
            )
        )

        XCTAssertFalse(response.ok)
        XCTAssertTrue(model.tasks.isEmpty)
    }
}
