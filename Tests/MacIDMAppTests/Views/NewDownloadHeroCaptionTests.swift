import XCTest

@testable import MacIDMApp

final class NewDownloadHeroCaptionTests: XCTestCase {
    func testJoinsSizeAndHost() {
        XCTAssertEqual(
            NewDownloadHeroCaption.text(sizeLabel: "12.4 MB", sourceHost: "cdn.example.com"),
            "12.4 MB · cdn.example.com"
        )
    }

    func testMissingHostLeavesOnlySize() {
        XCTAssertEqual(NewDownloadHeroCaption.text(sizeLabel: "约 1.2 GB", sourceHost: nil), "约 1.2 GB")
        XCTAssertEqual(NewDownloadHeroCaption.text(sizeLabel: "约 1.2 GB", sourceHost: "  "), "约 1.2 GB")
    }

    func testEmptySizeLeavesOnlyHost() {
        XCTAssertEqual(NewDownloadHeroCaption.text(sizeLabel: "", sourceHost: "example.com"), "example.com")
    }

    func testBothMissingIsEmpty() {
        XCTAssertEqual(NewDownloadHeroCaption.text(sizeLabel: " ", sourceHost: nil), "")
    }
}
