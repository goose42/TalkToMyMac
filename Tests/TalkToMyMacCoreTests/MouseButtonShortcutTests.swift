import XCTest
@testable import TalkToMyMacCore

final class MouseButtonShortcutTests: XCTestCase {

    func testLeftAndRightButtonsAreRejected() {
        XCTAssertNil(MouseButtonShortcut(buttonNumber: 0))
        XCTAssertNil(MouseButtonShortcut(buttonNumber: 1))
        XCTAssertNil(MouseButtonShortcut(buttonNumber: -1))
    }

    func testMiddleAndSideButtonsAreAccepted() {
        for number in 2...5 {
            XCTAssertEqual(MouseButtonShortcut(buttonNumber: number)?.buttonNumber, number)
        }
    }

    func testDisplayStringCountsButtonsFromOne() {
        XCTAssertEqual(MouseButtonShortcut(buttonNumber: 2)?.displayString, "Middle Button")
        XCTAssertEqual(MouseButtonShortcut(buttonNumber: 3)?.displayString, "Mouse Button 4")
        XCTAssertEqual(MouseButtonShortcut(buttonNumber: 4)?.displayString, "Mouse Button 5")
    }

    // MARK: Press handling

    private func press(bound: Int? = 3) -> MouseButtonPress {
        MouseButtonPress(shortcut: bound.flatMap(MouseButtonShortcut.init(buttonNumber:)))
    }

    func testBoundButtonTogglesOnPressOnlyAndIsConsumed() {
        var press = press()
        XCTAssertEqual(press.buttonDown(3), .toggle)
        XCTAssertTrue(press.buttonUp(3))
    }

    func testOtherButtonsPassThrough() {
        var press = press()
        XCTAssertEqual(press.buttonDown(4), .pass)
        XCTAssertFalse(press.buttonUp(4))
    }

    func testNothingIsConsumedWithoutABinding() {
        var press = press(bound: nil)
        XCTAssertEqual(press.buttonDown(3), .pass)
        XCTAssertFalse(press.buttonUp(3))
    }

    /// A release whose press the focused app already saw must reach that app too.
    func testReleaseWithoutConsumedPressPassesThrough() {
        var press = press()
        XCTAssertFalse(press.buttonUp(3))
    }

    func testReleaseIsConsumedOnce() {
        var press = press()
        _ = press.buttonDown(3)
        XCTAssertTrue(press.buttonUp(3))
        XCTAssertFalse(press.buttonUp(3))
    }

    /// Rebinding mid-press must not leave the focused app with an unmatched release.
    func testReleaseIsStillConsumedAfterRebinding() {
        var press = press()
        _ = press.buttonDown(3)
        press.shortcut = nil
        XCTAssertTrue(press.buttonUp(3))
    }

    /// The focused app never saw the press, so it mustn't see a drag from it either.
    func testDragIsConsumedOnlyWhileTheBoundButtonIsDown() {
        var press = press()
        XCTAssertFalse(press.consumesDrag(3))
        _ = press.buttonDown(3)
        XCTAssertTrue(press.consumesDrag(3))
        XCTAssertFalse(press.consumesDrag(4))
        _ = press.buttonUp(3)
        XCTAssertFalse(press.consumesDrag(3))
    }
}
