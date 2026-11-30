import XCTest

@testable import MacIDMApp

@MainActor
final class SiteCredentialStoreTests: XCTestCase {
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

    private func makeStore() -> (SiteCredentialStore, FakeSecrets, URL) {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("SiteCredentialStoreTests-\(UUID().uuidString)")
        let secrets = FakeSecrets()
        return (SiteCredentialStore(directory: directory, secrets: secrets), secrets, directory)
    }

    func testLongestDirectoryWinsAndPasswordNeverTouchesMetadata() throws {
        let (store, secrets, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let rootCredential = try store.save(
            host: "EXAMPLE.com", directoryPath: "/", username: "root", password: "root-secret")
        let privateCredential = try store.save(
            host: "example.com",
            directoryPath: "/private/",
            username: "alice",
            password: "correct horse"
        )

        let url = URL(string: "https://example.com/private/files/report.zip")!
        XCTAssertEqual(store.bestMatch(for: url)?.id, privateCredential.id)
        XCTAssertNil(store.bestMatch(for: URL(string: "https://sub.example.com/private/report.zip")!))
        XCTAssertEqual(
            store.bestMatch(for: URL(string: "https://example.com/privateer/report.zip")!)?.id,
            rootCredential.id
        )

        let metadata = try String(contentsOf: directory.appendingPathComponent("site-credentials.json"))
        XCTAssertFalse(metadata.contains("correct horse"))
        XCTAssertFalse(metadata.contains("root-secret"))
        XCTAssertEqual(secrets.values[privateCredential.id.uuidString], "correct horse")
        XCTAssertNil(
            store.credential(id: privateCredential.id, for: URL(string: "https://example.com/private/../public")!))

        let reloaded = SiteCredentialStore(directory: directory, secrets: secrets)
        XCTAssertEqual(reloaded.bestMatch(for: url)?.id, privateCredential.id)
        let context = reloaded.requestContext(for: url, credentialID: privateCredential.id, existing: nil)
        XCTAssertEqual(
            context.authorization,
            "Basic " + Data("alice:correct horse".utf8).base64EncodedString()
        )
    }

    func testEditingKeepsPasswordAndDeleteInvalidatesOldReference() throws {
        let (store, secrets, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        let saved = try store.save(
            host: "example.com",
            directoryPath: "/",
            username: "alice",
            password: "secret"
        )
        let edited = try store.save(
            host: "example.com",
            directoryPath: "/",
            username: "alice",
            password: "",
            editingID: saved.id
        )
        XCTAssertEqual(edited.id, saved.id)
        XCTAssertEqual(secrets.values[saved.id.uuidString], "secret")

        try store.delete(id: saved.id)
        let context = store.requestContext(
            for: URL(string: "https://example.com/file.zip")!,
            credentialID: saved.id,
            existing: nil
        )
        XCTAssertNil(context.authorization)
        XCTAssertNil(secrets.values[saved.id.uuidString])
    }

    func testInvalidBoundariesAreRejected() throws {
        let (store, _, directory) = makeStore()
        defer { try? FileManager.default.removeItem(at: directory) }
        XCTAssertThrowsError(
            try store.save(host: "https://example.com", directoryPath: "/", username: "a", password: "b"))
        XCTAssertThrowsError(
            try store.save(host: "example.com", directoryPath: "private", username: "a", password: "b"))
        XCTAssertThrowsError(try store.save(host: "example.com", directoryPath: "/", username: "a:b", password: "b"))
        XCTAssertThrowsError(try store.save(host: "example.com", directoryPath: "/", username: "a", password: ""))
    }
}
