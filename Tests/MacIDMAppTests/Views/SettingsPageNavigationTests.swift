import XCTest

@testable import MacIDMApp

/// 设置侧栏的上下方向键在页面列表内移动，到两端停住而不是绕回。
@MainActor
final class SettingsPageNavigationTests: XCTestCase {
    func testArrowStepMovesToAdjacentPage() {
        let pages = SettingsPage.allCases
        XCTAssertGreaterThan(pages.count, 2)
        XCTAssertEqual(SettingsView.page(from: pages[0], offset: 1), pages[1])
        XCTAssertEqual(SettingsView.page(from: pages[2], offset: -1), pages[1])
    }

    func testArrowStepClampsAtBothEnds() {
        let pages = SettingsPage.allCases
        XCTAssertEqual(SettingsView.page(from: pages[0], offset: -1), pages[0])
        XCTAssertEqual(SettingsView.page(from: pages[pages.count - 1], offset: 1), pages[pages.count - 1])
    }

    /// 侧栏每个分类的彩色图标底色互不相同，新增分类时不能与已有分类撞色。
    func testEveryPageHasDistinctIconColor() {
        let colors = SettingsPage.allCases.map { SettingsView.pageIconColor($0) }
        XCTAssertEqual(Set(colors).count, SettingsPage.allCases.count)
    }

    /// 「智能命名」独立成页，位于「外观」与「高级与关于」之间，且是唯一带「实验性」标记的分类。
    func testSmartNamingPageSitsBetweenAppearanceAndAdvanced() {
        let pages = SettingsPage.allCases
        guard let index = pages.firstIndex(of: .smartNaming), index > 0, index < pages.count - 1 else {
            return XCTFail("smartNaming must be an inner page")
        }
        XCTAssertEqual(pages[index - 1], .appearance)
        XCTAssertEqual(pages[index + 1], .advanced)
        XCTAssertEqual(SettingsView.page(from: .appearance, offset: 1), .smartNaming)
        XCTAssertEqual(pages.filter(\.isExperimental), [.smartNaming])
    }
}
