import Foundation
import XCTest

@testable import MacIDMApp

/// Background yt-dlp indicator: the center's begin/end bookkeeping and the
/// one-line text the menu bar row and the status bar show.
final class BackgroundActivityPresentationTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_000)

    private func activity(
        _ kind: BackgroundActivity.Kind = .inspectingMedia,
        host: String = "youtube.com",
        startedAt offset: TimeInterval = 0
    ) -> BackgroundActivity {
        BackgroundActivity(id: UUID(), kind: kind, host: host, startedAt: start.addingTimeInterval(offset))
    }

    func testSummaryNamesTheJobAndSiteForOneActivity() {
        XCTAssertEqual(BackgroundActivityPresentation.summary(for: []), "")
        XCTAssertEqual(BackgroundActivityPresentation.summary(for: [activity()]), "正在解析画质 · youtube.com")
        XCTAssertEqual(
            BackgroundActivityPresentation.summary(for: [activity(.fetchingTitle, host: "")]),
            "正在读取视频标题"
        )
    }

    func testSummaryCountsSeveralActivitiesAndTheTooltipListsEach() {
        let list = [activity(), activity(.fetchingTitle, host: "youtu.be", startedAt: 3)]
        XCTAssertEqual(BackgroundActivityPresentation.summary(for: list), "yt-dlp 正在后台处理 2 个链接")
        XCTAssertEqual(
            BackgroundActivityPresentation.tooltip(for: list),
            "正在解析画质 · youtube.com\n正在读取视频标题 · youtu.be"
        )
    }

    func testElapsedCountsFromTheOldestActivity() {
        let list = [activity(startedAt: 5), activity(startedAt: 0)]
        XCTAssertNil(BackgroundActivityPresentation.elapsed(for: [], now: start))
        XCTAssertEqual(BackgroundActivityPresentation.elapsed(for: list, now: start.addingTimeInterval(12)), "00:12")
        XCTAssertEqual(BackgroundActivityPresentation.elapsed(for: list, now: start.addingTimeInterval(65)), "01:05")
        // A clock that steps backwards never shows a negative time.
        XCTAssertEqual(BackgroundActivityPresentation.elapsed(for: list, now: start.addingTimeInterval(-3)), "00:00")
    }

    func testDisplayHostDropsWWWAndNeverKeepsPathOrQuery() {
        let url = URL(string: "https://www.YouTube.com/watch?v=abc&sig=secret")!
        XCTAssertEqual(BackgroundActivityCenter.displayHost(for: url), "youtube.com")
        let mobile = URL(string: "https://m.youtube.com/x")!
        XCTAssertEqual(BackgroundActivityCenter.displayHost(for: mobile), "m.youtube.com")
    }

    @MainActor
    func testCenterEndsOnlyTheMatchingActivity() {
        let center = BackgroundActivityCenter()
        let url = URL(string: "https://www.youtube.com/watch?v=abc")!
        let first = center.begin(.inspectingMedia, url: url, now: start)
        let second = center.begin(.fetchingTitle, url: url, now: start)
        XCTAssertEqual(center.activities.map(\.id), [first, second])
        center.end(first)
        XCTAssertEqual(center.activities.map(\.id), [second])
        center.end(first)
        XCTAssertEqual(center.activities.map(\.id), [second], "ending twice is harmless")
        center.end(second)
        XCTAssertTrue(center.activities.isEmpty)
    }
}
