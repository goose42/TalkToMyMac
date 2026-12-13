import XCTest
@testable import TalkToMyMacCore

final class RecordingSampleTests: XCTestCase {
    private let ids = (0..<200).map { "recording-\($0)" }

    func testCountRoundsAndNeverDropsToZero() {
        XCTAssertEqual(RecordingSample.count(percentage: 10, of: 960), 96)
        XCTAssertEqual(RecordingSample.count(percentage: 100, of: 7), 7)
        XCTAssertEqual(RecordingSample.count(percentage: 1, of: 7), 1)
        XCTAssertEqual(RecordingSample.count(percentage: 10, of: 0), 0)
    }

    func testPercentageIsKeptWithinRange() {
        XCTAssertEqual(RecordingSample.count(percentage: 250, of: 10), 10)
        XCTAssertEqual(RecordingSample.count(percentage: -5, of: 10), 1)
    }

    func testPicksDistinctRecordingsFromTheCollection() {
        let picked = RecordingSample.pick(from: ids, percentage: 25, seed: 1)
        XCTAssertEqual(picked.count, 50)
        XCTAssertEqual(Set(picked).count, 50)
        XCTAssertTrue(Set(picked).isSubset(of: ids))
    }

    func testSameSeedPicksTheSameRecordingsWhateverOrderTheyArriveIn() {
        XCTAssertEqual(RecordingSample.pick(from: ids, percentage: 10, seed: 42),
                       RecordingSample.pick(from: ids.reversed(), percentage: 10, seed: 42))
    }

    func testDifferentSeedsPickDifferentRecordings() {
        XCTAssertNotEqual(Set(RecordingSample.pick(from: ids, percentage: 10, seed: 1)),
                          Set(RecordingSample.pick(from: ids, percentage: 10, seed: 2)))
    }

    func testRaisingThePercentageKeepsWhatWasAlreadyPicked() {
        let small = RecordingSample.pick(from: ids, percentage: 10, seed: 7)
        let large = RecordingSample.pick(from: ids, percentage: 20, seed: 7)
        XCTAssertEqual(Array(large.prefix(small.count)), small)
    }
}
