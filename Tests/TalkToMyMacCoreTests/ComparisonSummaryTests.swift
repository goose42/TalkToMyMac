import XCTest
@testable import TalkToMyMacCore

final class ComparisonSummaryTests: XCTestCase {
    private let pairs = [
        TranscriptPair(id: "same", a: "hello there world now", b: "hello there world now"),
        TranscriptPair(id: "case", a: "hello there", b: "Hello there."),
        TranscriptPair(id: "small", a: "open the port now", b: "open the pod now"),
        TranscriptPair(id: "large", a: "one two", b: "three four"),
    ]

    func testDisagreementIsWeightedByWords() {
        // 3 changed words out of 4 + 2 + 4 + 2.
        XCTAssertEqual(ComparisonSummary(pairs: pairs, mode: .wordsOnly).disagreement!, 3.0 / 12, accuracy: 1e-9)
        XCTAssertEqual(ComparisonSummary(pairs: pairs, mode: .exact).disagreement!, 5.0 / 12, accuracy: 1e-9)
        XCTAssertNil(ComparisonSummary(pairs: [], mode: .exact).disagreement)
    }

    func testDifferingRecordingsComeBiggestDifferenceFirst() {
        let summary = ComparisonSummary(pairs: pairs, mode: .wordsOnly)
        XCTAssertEqual(summary.ranked.map(\.id), ["large", "small", "same", "case"])
        XCTAssertEqual(summary.ranked.filter { $0.changes > 0 }.map(\.id), ["large", "small"])
        XCTAssertEqual(summary.differingCount, 2)
    }

    func testTallyCountsEachVerdict() {
        let tally = VerdictTally([.a, .a, .b, .tie, .neither])
        XCTAssertEqual(tally.a, 2)
        XCTAssertEqual(tally.b, 1)
        XCTAssertEqual(tally.tie, 1)
        XCTAssertEqual(tally.neither, 1)
        XCTAssertEqual(tally.total, 5)
    }
}
