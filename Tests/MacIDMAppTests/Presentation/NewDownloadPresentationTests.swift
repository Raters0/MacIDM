import XCTest

@testable import MacIDMApp

final class NewDownloadPresentationTests: XCTestCase {
    // MARK: - Compact address

    func testPlainURLShowsHostAndPathWithoutScheme() {
        let compact = NewDownloadPresentation.compactAddress("https://example.com/files/report.pdf")
        XCTAssertEqual(compact.text, "example.com/files/report.pdf")
        XCTAssertFalse(compact.omitsQueryOrFragment)
    }

    func testLongSignedQueryIsDroppedFromDisplayOnly() {
        let signature = String(repeating: "A1b2", count: 400)
        let raw = "https://cdn.example.com/v/clip.mp4?X-Amz-Signature=\(signature)&Expires=1#t=10"
        let compact = NewDownloadPresentation.compactAddress(raw)
        XCTAssertEqual(compact.text, "cdn.example.com/v/clip.mp4")
        XCTAssertTrue(compact.omitsQueryOrFragment)
        XCTAssertFalse(compact.text.contains("Signature"))
    }

    func testIDNHostAndUnencodedPathAreKeptVerbatim() {
        let compact = NewDownloadPresentation.compactAddress("  https://例子.测试/视频/第一集.mp4?token=x \n")
        XCTAssertEqual(compact.text, "例子.测试/视频/第一集.mp4")
        XCTAssertTrue(compact.omitsQueryOrFragment)
    }

    func testUserinfoIsNeverDisplayed() {
        let compact = NewDownloadPresentation.compactAddress("https://user:secret@example.com:8443/a")
        XCTAssertEqual(compact.text, "example.com:8443/a")
    }

    func testNonURLTextIsReturnedTrimmed() {
        XCTAssertEqual(NewDownloadPresentation.compactAddress("  not a url  ").text, "not a url")
        XCTAssertEqual(NewDownloadPresentation.compactAddress("example.com/a?b=c").text, "example.com/a?b=c")
        XCTAssertEqual(NewDownloadPresentation.compactAddress("https:///path").text, "https:///path")
        XCTAssertEqual(NewDownloadPresentation.compactAddress("").text, "")
    }

    func testAddressWithoutPathShowsHostOnly() {
        XCTAssertEqual(NewDownloadPresentation.compactAddress("https://example.com").text, "example.com")
        XCTAssertEqual(NewDownloadPresentation.compactAddress("https://example.com/").text, "example.com")
        let query = NewDownloadPresentation.compactAddress("https://example.com?id=1")
        XCTAssertEqual(query.text, "example.com")
        XCTAssertTrue(query.omitsQueryOrFragment)
    }

    // MARK: - Advanced options summary

    func testDefaultAdvancedOptionsProduceNoSummary() {
        XCTAssertEqual(
            NewDownloadPresentation.advancedOptionsSummary(
                expectedSHA256: "  ", priority: 0, maximumParallelRequests: 8, defaultParallelRequests: 8
            ),
            []
        )
    }

    func testEveryNonDefaultAdvancedOptionIsSummarized() {
        let parts = NewDownloadPresentation.advancedOptionsSummary(
            expectedSHA256: "abc", priority: -1, maximumParallelRequests: 16, defaultParallelRequests: 8
        )
        XCTAssertEqual(parts.count, 3)
        XCTAssertTrue(parts[0].contains("16"))
        XCTAssertTrue(parts[2].contains("SHA-256"))
    }

    // MARK: - Status line priority

    func testErrorOutranksWarningAndInfoRegardlessOfOrder() {
        let info = NewDownloadPresentation.Hint(severity: .info, text: "info", systemImage: "info.circle")
        let warning = NewDownloadPresentation.Hint(severity: .warning, text: "warn", systemImage: "triangle")
        let error = NewDownloadPresentation.Hint(severity: .error, text: "err", systemImage: "xmark")
        XCTAssertEqual(NewDownloadPresentation.primaryHint(from: [info, warning, error])?.text, "err")
        XCTAssertEqual(NewDownloadPresentation.primaryHint(from: [info, warning])?.text, "warn")
        XCTAssertNil(NewDownloadPresentation.primaryHint(from: []))
    }

    func testEqualSeverityKeepsTheFirstCandidate() {
        let first = NewDownloadPresentation.Hint(severity: .info, text: "first", systemImage: "a")
        let second = NewDownloadPresentation.Hint(severity: .info, text: "second", systemImage: "b")
        XCTAssertEqual(NewDownloadPresentation.primaryHint(from: [first, second])?.text, "first")
    }
}
