import CoreServices
import Darwin
import XCTest

@testable import IDMEngine

/// Published downloads carry browser-equivalent provenance: a web-download
/// quarantine record and a "Where from" list, both limited to sanitized
/// http(s) URLs so signed tokens and credentials never reach disk metadata.
final class DownloadProvenanceMetadataTests: XCTestCase {
    func testSanitizedURLStripsCredentialsQueryAndFragment() {
        XCTAssertEqual(
            DownloadProvenanceMetadata.sanitizedURL("https://user:pw@cdn.example.com/a/b.dmg?sig=secret#top"),
            "https://cdn.example.com/a/b.dmg"
        )
        XCTAssertEqual(
            DownloadProvenanceMetadata.sanitizedURL("HTTP://example.com/file.zip?token=1"),
            "http://example.com/file.zip"
        )
    }

    func testSanitizedURLRejectsNonWebAndHostlessInput() {
        XCTAssertNil(DownloadProvenanceMetadata.sanitizedURL(nil))
        XCTAssertNil(DownloadProvenanceMetadata.sanitizedURL(""))
        XCTAssertNil(DownloadProvenanceMetadata.sanitizedURL("not a url"))
        XCTAssertNil(DownloadProvenanceMetadata.sanitizedURL("file:///Users/me/secret.txt"))
        XCTAssertNil(DownloadProvenanceMetadata.sanitizedURL("ftp://example.com/file.zip"))
        XCTAssertNil(DownloadProvenanceMetadata.sanitizedURL("data:text/plain,hello"))
        XCTAssertNil(DownloadProvenanceMetadata.sanitizedURL("https:///missing-host"))
    }

    func testWhereFromsOrdersDownloadThenReferrerAndDeduplicates() {
        XCTAssertEqual(
            DownloadProvenanceMetadata.whereFroms(
                downloadURL: "https://cdn.example.com/app.dmg?Expires=1&Signature=x",
                referrerURL: "https://example.com/download?ref=mail#latest"
            ),
            ["https://cdn.example.com/app.dmg", "https://example.com/download"]
        )
        XCTAssertEqual(
            DownloadProvenanceMetadata.whereFroms(
                downloadURL: "https://example.com/page?a=1",
                referrerURL: "https://example.com/page?b=2"
            ),
            ["https://example.com/page"]
        )
        XCTAssertEqual(
            DownloadProvenanceMetadata.whereFroms(downloadURL: "blob:https://example.com/x", referrerURL: nil),
            []
        )
        XCTAssertNil(DownloadProvenanceMetadata.whereFromsPayload([]))
    }

    func testQuarantineKeysMatchLaunchServicesConstants() {
        XCTAssertEqual(DownloadProvenanceMetadata.QuarantineKey.type, kLSQuarantineTypeKey as String)
        XCTAssertEqual(
            DownloadProvenanceMetadata.QuarantineKey.typeWebDownload,
            kLSQuarantineTypeWebDownload as String
        )
        XCTAssertEqual(DownloadProvenanceMetadata.QuarantineKey.agentName, kLSQuarantineAgentNameKey as String)
        XCTAssertEqual(DownloadProvenanceMetadata.QuarantineKey.dataURL, kLSQuarantineDataURLKey as String)
        XCTAssertEqual(DownloadProvenanceMetadata.QuarantineKey.originURL, kLSQuarantineOriginURLKey as String)
    }

    func testQuarantinePropertiesUseSanitizedURLsAndWebDownloadType() {
        let properties = DownloadProvenanceMetadata.quarantineProperties(
            downloadURL: "https://user:pw@cdn.example.com/app.pkg?token=abc",
            referrerURL: nil
        )
        XCTAssertEqual(properties["LSQuarantineType"] as? String, "LSQuarantineTypeWebDownload")
        XCTAssertEqual(properties["LSQuarantineAgentName"] as? String, "MacIDM")
        XCTAssertEqual(
            (properties["LSQuarantineDataURL"] as? URL)?.absoluteString,
            "https://cdn.example.com/app.pkg"
        )
        XCTAssertNil(properties["LSQuarantineOriginURL"])
    }

    func testApplyWritesQuarantineAndBinaryPlistWhereFroms() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("macidm-provenance-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("installer.dmg")
        try Data("payload".utf8).write(to: file)

        let failures = DownloadProvenanceMetadata.apply(
            to: file,
            downloadURL: "https://cdn.example.com/installer.dmg?X-Amz-Signature=secret",
            referrerURL: "https://example.com/downloads#mac"
        )
        XCTAssertEqual(failures, [])

        let raw = try XCTUnwrap(readExtendedAttribute(DownloadProvenanceMetadata.whereFromsAttributeName, of: file))
        XCTAssertTrue(raw.starts(with: Data("bplist00".utf8)), "Finder 读取二进制 plist")
        let decoded = try PropertyListSerialization.propertyList(from: raw, options: [], format: nil)
        XCTAssertEqual(
            decoded as? [String],
            ["https://cdn.example.com/installer.dmg", "https://example.com/downloads"]
        )
        XCTAssertFalse(String(decoding: raw, as: UTF8.self).contains("secret"))

        let quarantine = try XCTUnwrap(readExtendedAttribute("com.apple.quarantine", of: file))
        XCTAssertTrue(String(decoding: quarantine, as: UTF8.self).contains("MacIDM"), "隔离记录带有 agent 名称")
    }

    func testApplyReportsFailuresForMissingFileWithoutThrowing() {
        let missing = FileManager.default.temporaryDirectory
            .appendingPathComponent("macidm-provenance-missing-\(UUID().uuidString).zip")
        let failures = DownloadProvenanceMetadata.apply(
            to: missing,
            downloadURL: "https://example.com/file.zip",
            referrerURL: nil
        )
        XCTAssertEqual(failures, [.quarantine, .whereFroms])
    }

    private func readExtendedAttribute(_ name: String, of url: URL) -> Data? {
        let size = getxattr(url.path, name, nil, 0, 0, 0)
        guard size > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        let read = getxattr(url.path, name, &buffer, size, 0, 0)
        guard read == size else { return nil }
        return Data(buffer)
    }
}
