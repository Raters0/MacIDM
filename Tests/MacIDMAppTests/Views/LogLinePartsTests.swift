import XCTest

@testable import MacIDMApp

final class LogLinePartsTests: XCTestCase {
    func testSplitsLoggerLineIntoPartsThatRejoinToTheOriginal() throws {
        let line = "2026-11-17T08:30:12Z [warning] [download] Range request rejected [id=42]"
        let parts = try XCTUnwrap(LogLineParts(line: line))

        XCTAssertEqual(parts.timestamp, "2026-11-17T08:30:12Z ")
        XCTAssertEqual(parts.level, "[warning] ")
        XCTAssertEqual(parts.levelName, "warning")
        XCTAssertEqual(parts.category, "[download]")
        XCTAssertEqual(parts.message, " Range request rejected [id=42]")
        XCTAssertEqual(
            String(parts.timestamp + parts.level + parts.category + parts.message),
            line
        )
    }

    func testAcceptsEveryLevelTheLoggerWrites() {
        for level in ["debug", "info", "warning", "error"] {
            let parts = LogLineParts(line: "2026-11-17T08:30:12Z [\(level)] [ui] ok")
            XCTAssertEqual(parts?.levelName, Substring(level))
        }
    }

    func testKeepsAnEmptyMessage() throws {
        let parts = try XCTUnwrap(LogLineParts(line: "2026-11-17T08:30:12Z [info] [system]"))
        XCTAssertEqual(parts.category, "[system]")
        XCTAssertEqual(parts.message, "")
    }

    func testRejectsLinesWithoutTheLoggerPrefix() {
        let unmatched = [
            "",
            "plain text without brackets",
            "[info] [ui] missing timestamp",
            "2026-11-17T08:30:12Z [notice] [ui] unknown level",
            "2026-11-17T08:30:12Z [info][ui] missing space between tokens",
            "2026-11-17T08:30:12Z [info] message without category",
            "2026-11-17T08:30:12Z [info] [] empty category",
            "2026-11-17T08:30:12Z [info",
        ]
        for line in unmatched {
            XCTAssertNil(LogLineParts(line: line), line)
        }
    }
}
