import XCTest
@testable import TalkToMyMacCore

final class InputGainTests: XCTestCase {

    func testRaisesEachControlToFull() {
        XCTAssertEqual(InputGain.changes(current: [1: 0.5, 2: 0.7]), [1: 1, 2: 1])
    }

    func testLeavesControlsAlreadyAtFullAlone() {
        XCTAssertEqual(InputGain.changes(current: [0: 1]), [:])
        XCTAssertEqual(InputGain.changes(current: [1: 1, 2: 0.4]), [2: 1])
    }

    func testNoControlsMeansNoChanges() {
        XCTAssertEqual(InputGain.changes(current: [:]), [:])
    }
}
