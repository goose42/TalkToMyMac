import XCTest
@testable import TalkToMyMacCore

final class SentenceFitTests: XCTestCase {
    private static let names: Set<String> = ["Sam", "Sam's", "Monday"]

    /// Fits `text` at the `|` in `box`.
    private func fit(_ text: String, _ box: String, dictionary: [DictionaryEntry] = [],
                     language: String? = "en") -> String {
        let sides = box.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        return SentenceFit.apply(text, in: CursorContext(before: sides[0], after: sides[1]),
                                 dictionary: dictionary, language: language) { !Self.names.contains($0) }
    }

    func testMidSentenceLosesCapitalAndPeriod() {
        XCTAssertEqual(fit("Quick brown.", "The | fox jumped"), "quick brown")
        XCTAssertEqual(fit("We should ship it.", "I think that |."), "we should ship it")
        XCTAssertEqual(fit("Last week.", "We met, |, in London"), "last week")
    }

    func testEndOfUnfinishedSentenceKeepsPeriod() {
        XCTAssertEqual(fit("We should ship it.", "I think that |"), "we should ship it.")
        XCTAssertEqual(fit("We should ship it.", "I think that |\nNext line"), "we should ship it.")
        XCTAssertEqual(fit("We should ship it.", "I think that |  "), "we should ship it.")
    }

    func testSentenceStartIsUnchanged() {
        for box in ["|", "Done. |", "Really? |", "Wow! |", "Well… |", "He said \"no.\" |", "(Done.) |",
                    "An unfinished line\n|", "Done. | Next one.", "- |", "* |", "1. |", "> |", "## |", "好。|"] {
            XCTAssertEqual(fit("We should ship it.", box), "We should ship it.", box)
        }
    }

    func testAbbreviationsDontEndASentence() {
        XCTAssertEqual(fit("The red one.", "Pick one, e.g. | today"), "the red one")
        XCTAssertEqual(fit("The red one.", "Blue vs. |"), "the red one.")
        XCTAssertEqual(fit("The red one.", "A color (i.e. |)"), "the red one")
    }

    func testKeepsWordsThatAreAlwaysCapitalized() {
        XCTAssertEqual(fit("Sam.", "I met | yesterday"), "Sam")
        XCTAssertEqual(fit("Sam's dog.", "I met | yesterday"), "Sam's dog")
        XCTAssertEqual(fit("Monday.", "See you | then"), "Monday")
        XCTAssertEqual(fit("I agree.", "Yes, | fully"), "I agree")
        XCTAssertEqual(fit("I'm in.", "Yes, | fully"), "I'm in")
        XCTAssertEqual(fit("OK.", "It was | then"), "OK")
        XCTAssertEqual(fit("iPhone.", "My | broke"), "iPhone")
    }

    /// macOS's spell checker accepts "sam" and "john", so it can't be relied on for names.
    func testKeepsNamesTheSpellCheckerAcceptsInLowercase() {
        let context = CursorContext(before: "I met ", after: " yesterday")
        for (said, pasted) in [("Sam.", "Sam"), ("John Smith.", "John Smith"), ("Mike's dog.", "Mike's dog"),
                               ("Quick brown.", "quick brown")] {
            XCTAssertEqual(SentenceFit.apply(said, in: context, dictionary: [], language: "en") { _ in true }, pasted)
        }
    }

    func testLowercasesContractions() {
        XCTAssertEqual(fit("Couldn't go.", "We | then"), "couldn't go")
    }

    func testKeepsDictionaryTerms() {
        let dictionary = [DictionaryEntry(written: "Render", type: .properNoun)]
        XCTAssertEqual(fit("Render workflows.", "We use | daily", dictionary: dictionary), "Render workflows")
        XCTAssertEqual(fit("Rendering pages.", "We like | daily", dictionary: dictionary), "rendering pages")
    }

    func testOtherLanguagesKeepTheirCapitals() {
        XCTAssertEqual(fit("Hund.", "Der | ist hier", language: "de"), "Hund")
    }

    func testDetectsTheLanguageFromTheTextBoxToo() {
        XCTAssertEqual(fit("Call Sam.", "When you get home this evening please | about the party", language: nil), "call Sam")
    }

    func testKeepsOtherEndings() {
        XCTAssertEqual(fit("Really?", "Was it | then"), "really?")
        XCTAssertEqual(fit("Wow!", "It was | then"), "wow!")
        XCTAssertEqual(fit("Well...", "It was | then"), "well...")
    }

    func testOnlyTheEdgesChange() {
        XCTAssertEqual(fit("It broke. We fixed it.", "Then | quickly"), "it broke. We fixed it")
    }

    func testAddsMissingSpaces() {
        XCTAssertEqual(fit("Quick brown.", "the|fox"), " quick brown ")
        XCTAssertEqual(fit("Next one.", "Done.|"), " Next one.")
        XCTAssertEqual(fit("Next one.", "Done. |Then this."), "Next one. ")
        XCTAssertEqual(fit("The red one.", "We bought, \"finally\"|"), " the red one.")
    }

    func testAddsNoSpaceBesidePunctuationThatHugsTheWord() {
        XCTAssertEqual(fit("The red one.", "Pick it (|)"), "the red one")
        XCTAssertEqual(fit("The red one.", "Pick \"|\" now"), "the red one")
        XCTAssertEqual(fit("The red one.", "Pick “|” now"), "the red one")
        XCTAssertEqual(fit("Channel.", "Post in #|, please"), "channel")
        XCTAssertEqual(fit("Or.", "and/|"), "or.")
    }

    func testAddsNoSpaceInScriptsWithoutThem() {
        XCTAssertEqual(fit("世界", "你好|吗", language: "zh"), "世界")
    }

    func testLeavesMultipleLinesAlone() {
        XCTAssertEqual(fit("Hi Sam,\n\nThanks.", "The|fox"), "Hi Sam,\n\nThanks.")
    }

    func testEmptyStaysEmpty() {
        XCTAssertEqual(fit("", "the|fox"), "")
    }
}
