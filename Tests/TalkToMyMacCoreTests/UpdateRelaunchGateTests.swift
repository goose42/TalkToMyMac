import XCTest
@testable import TalkToMyMacCore

final class UpdateRelaunchGateTests: XCTestCase {
    func testRelaunchesRightAwayWhenIdle() {
        var gate = UpdateRelaunchGate()
        XCTAssertTrue(gate.canRelaunch)
        XCTAssertFalse(gate.postponeIfBusy())
    }

    func testWaitsForRecording() {
        var gate = UpdateRelaunchGate()
        gate.setRecording(true)
        XCTAssertTrue(gate.postponeIfBusy())
        XCTAssertFalse(gate.takePostponedRelaunch())
        gate.setRecording(false)
        XCTAssertTrue(gate.takePostponedRelaunch())
    }

    /// The recorder is idle again while the text is still being transcribed and pasted.
    func testWaitsForTranscriptionAfterRecording() {
        var gate = UpdateRelaunchGate()
        gate.setRecording(true)
        XCTAssertTrue(gate.postponeIfBusy())
        gate.beginProcessing()
        gate.setRecording(false)
        XCTAssertFalse(gate.takePostponedRelaunch())
        gate.endProcessing()
        XCTAssertTrue(gate.takePostponedRelaunch())
    }

    func testWaitsForEveryOverlappingDictation() {
        var gate = UpdateRelaunchGate()
        gate.beginProcessing()
        gate.beginProcessing()
        XCTAssertTrue(gate.postponeIfBusy())
        gate.endProcessing()
        XCTAssertFalse(gate.takePostponedRelaunch())
        gate.endProcessing()
        XCTAssertTrue(gate.takePostponedRelaunch())
    }

    func testRelaunchesOnlyOnce() {
        var gate = UpdateRelaunchGate()
        gate.beginProcessing()
        XCTAssertTrue(gate.postponeIfBusy())
        gate.endProcessing()
        XCTAssertTrue(gate.takePostponedRelaunch())
        XCTAssertFalse(gate.takePostponedRelaunch())
    }

    func testNothingToRelaunchWithoutAnUpdate() {
        var gate = UpdateRelaunchGate()
        gate.beginProcessing()
        gate.endProcessing()
        XCTAssertFalse(gate.takePostponedRelaunch())
    }

    func testExtraEndIsIgnored() {
        var gate = UpdateRelaunchGate()
        gate.endProcessing()
        gate.beginProcessing()
        XCTAssertFalse(gate.canRelaunch)
    }
}
