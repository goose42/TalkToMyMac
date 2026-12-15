import XCTest
@testable import TalkToMyMacCore

final class CursorContextTests: XCTestCase {
    private func context(_ text: String, _ location: Int, _ length: Int = 0) -> CursorContext? {
        CursorContext(text: text, selection: NSRange(location: location, length: length))
    }

    func testSplitsAtTheCursor() {
        XCTAssertEqual(context("The fox", 4), CursorContext(before: "The ", after: "fox"))
    }

    func testLeavesOutTheSelection() {
        XCTAssertEqual(context("The red fox", 4, 3), CursorContext(before: "The ", after: " fox"))
    }

    func testCountsInUTF16() {
        XCTAssertEqual(context("👍🏽 ok", 4), CursorContext(before: "👍🏽", after: " ok"))
    }

    func testAllowsTheEnds() {
        XCTAssertEqual(context("", 0), CursorContext(before: "", after: ""))
        XCTAssertEqual(context("Hi", 2), CursorContext(before: "Hi", after: ""))
    }

    func testRejectsRangesOutsideTheText() {
        XCTAssertNil(context("Hi", 3))
        XCTAssertNil(context("Hi", 1, 5))
        XCTAssertNil(context("Hi", NSNotFound))
        XCTAssertNil(context("Hi", -1))
        XCTAssertNil(context("Hi", 1, Int.max))
    }

    func testKeepsOnlyTheTextNearTheCursor() {
        let text = String(repeating: "a", count: 1000)
        let result = context(text, 500)
        XCTAssertEqual(result?.before.count, CursorContext.reach)
        XCTAssertEqual(result?.after.count, CursorContext.reach)
    }

    /// Web editors put invisible characters in otherwise empty lines.
    func testDropsInvisibleCharacters() {
        XCTAssertEqual(CursorContext(before: "The \u{200B}", after: "\u{FEFF}"), CursorContext(before: "The ", after: ""))
    }
}
