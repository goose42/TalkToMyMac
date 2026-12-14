import XCTest
@testable import TalkToMyMacCore

final class BlindOrderTests: XCTestCase {

    func testOrderIsStableForARecording() {
        // Pinned values: the order must survive a relaunch, so it can't use Swift's `Hasher`.
        let order = (0..<8).map { BlindOrder.showsAFirst(recordingID: "r\($0)", seed: 99) }
        XCTAssertEqual(order, (0..<8).map { BlindOrder.showsAFirst(recordingID: "r\($0)", seed: 99) })
        XCTAssertEqual(BlindOrder.hash("a"), 0xaf63dc4c8601ec8c) // FNV-1a reference value
    }

    func testModelsAreShuffledRoughlyEvenly() {
        let first = (0..<1_000).filter { BlindOrder.showsAFirst(recordingID: "recording-\($0)", seed: 5) }.count
        XCTAssertTrue((430...570).contains(first), "\(first) of 1000")
    }

    func testSeedChangesTheOrder() {
        let ids = (0..<64).map(String.init)
        XCTAssertNotEqual(ids.map { BlindOrder.showsAFirst(recordingID: $0, seed: 1) },
                          ids.map { BlindOrder.showsAFirst(recordingID: $0, seed: 2) })
    }

    func testPreviewFollowsTheShuffledOrder() {
        let ids = (0..<64).map(String.init)
        let previews = ids.map { BlindOrder.preview(a: "A", b: "B", recordingID: $0, seed: 3) }
        XCTAssertEqual(previews, ids.map { BlindOrder.showsAFirst(recordingID: $0, seed: 3) ? "A" : "B" })
        XCTAssertEqual(Set(previews), ["A", "B"])
    }

    func testPreviewFallsBackWhenTheFirstModelHeardNothing() {
        for id in (0..<16).map(String.init) {
            XCTAssertEqual(BlindOrder.preview(a: "", b: "B", recordingID: id, seed: 3), "B")
            XCTAssertEqual(BlindOrder.preview(a: "A", b: "", recordingID: id, seed: 3), "A")
        }
    }
}
