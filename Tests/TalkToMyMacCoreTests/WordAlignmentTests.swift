import XCTest
@testable import TalkToMyMacCore

final class WordAlignmentTests: XCTestCase {

    private func changed(_ words: [WordAlignment.Word]) -> [String] {
        words.filter(\.isChanged).map(\.text)
    }

    func testIdenticalTextHasNothingToHighlight() {
        let alignment = WordAlignment("the quick fox", "the quick fox", mode: .exact)
        XCTAssertEqual(alignment.changes, 0)
        XCTAssertEqual(alignment.rate, 0)
        XCTAssertEqual(alignment.first.map(\.text), ["the", "quick", "fox"])
        XCTAssertTrue(changed(alignment.first).isEmpty)
    }

    func testSubstitutionMarksTheWordOnBothSides() {
        let alignment = WordAlignment("open the port now", "open the pod now", mode: .exact)
        XCTAssertEqual(alignment.changes, 1)
        XCTAssertEqual(changed(alignment.first), ["port"])
        XCTAssertEqual(changed(alignment.second), ["pod"])
        XCTAssertEqual(alignment.rate, 0.25)
    }

    func testInsertionMarksOnlyTheSideThatHasTheWord() {
        let alignment = WordAlignment("send email", "send the email now", mode: .exact)
        XCTAssertEqual(alignment.changes, 2)
        XCTAssertEqual(changed(alignment.first), [])
        XCTAssertEqual(changed(alignment.second), ["the", "now"])
    }

    func testOneSideEmpty() {
        let alignment = WordAlignment("", "hello there", mode: .exact)
        XCTAssertEqual(alignment.changes, 2)
        XCTAssertEqual(alignment.rate, 1)
        XCTAssertEqual(changed(alignment.second), ["hello", "there"])
        XCTAssertEqual(WordAlignment("", "", mode: .exact).rate, 0)
    }

    func testExactModeAgreesWithWordDiff() {
        let a = "the very lazy cat sleeps", b = "the lazy dog sleeps today"
        XCTAssertEqual(WordAlignment(a, b, mode: .exact).changes, WordDiff.changedWords(from: a, to: b))
    }

    func testCaseAndPunctuationCountOnlyInExactMode() {
        XCTAssertEqual(WordAlignment("hello world", "Hello, world.", mode: .exact).changes, 2)
        XCTAssertEqual(WordAlignment("hello world", "Hello, world.", mode: .wordsOnly).changes, 0)
    }

    func testWordsOnlyKeepsTheOriginalTextForDisplay() {
        XCTAssertEqual(WordAlignment("a", "\"Hello,\"", mode: .wordsOnly).second.map(\.text), ["\"Hello,\""])
    }

    func testWordsOnlyStillSeesMeaningfulSymbols() {
        XCTAssertEqual(WordAlignment("3.5", "35", mode: .wordsOnly).changes, 1)
        XCTAssertEqual(WordAlignment("5%", "5", mode: .wordsOnly).changes, 1)
        XCTAssertEqual(WordAlignment("it’s", "it's", mode: .wordsOnly).changes, 0)
    }

    func testWordsOnlyIgnoresStandalonePunctuation() {
        let alignment = WordAlignment("yes - exactly", "yes exactly", mode: .wordsOnly)
        XCTAssertEqual(alignment.changes, 0)
        XCTAssertEqual(alignment.first.map(\.text), ["yes", "-", "exactly"])
        XCTAssertTrue(changed(alignment.first).isEmpty)
    }
}
