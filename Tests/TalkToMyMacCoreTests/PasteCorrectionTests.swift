import XCTest
@testable import TalkToMyMacCore

final class PasteCorrectionTests: XCTestCase {
    private let ordinary: Set<String> = ["we", "send", "the", "traces", "to", "hotel", "every", "day", "tuesday", "thursday",
                                         "their", "there", "cuba", "needs", "use", "off", "store", "hook", "meet", "on"]

    private func find(_ pasted: String, _ after: String, raw: String? = nil, before: String? = nil) -> [PasteCorrection] {
        PasteCorrection.find(pasted: pasted, raw: raw ?? pasted, before: before ?? pasted, after: after,
                             isOrdinary: { self.ordinary.contains($0.lowercased()) })
    }

    // MARK: Finding corrections

    func testFindsAReplacedWord() {
        XCTAssertEqual(find("We send the traces to hotel every day.", "We send the traces to OTel every day."),
                       [PasteCorrection(heard: "hotel", written: "OTel", replacesOrdinaryWords: true)])
    }

    func testFindsAWordReplacedAtTheEndAndDropsPunctuation() {
        XCTAssertEqual(find("We send the traces to Hotel.", "We send the traces to OTel.").map(\.heard), ["hotel"])
        XCTAssertEqual(find("We send the traces to Hotel.", "We send the traces to OTel.").map(\.written), ["OTel"])
    }

    func testFindsSeveralWordsReplacedByOne() {
        XCTAssertEqual(find("the use off store hook", "the useAuthStore hook"),
                       [PasteCorrection(heard: "use off store", written: "useAuthStore", replacesOrdinaryWords: true)])
        XCTAssertEqual(find("ask V Sweswaren to meet", "ask Visweswaran to meet"),
                       [PasteCorrection(heard: "V Sweswaren", written: "Visweswaran", replacesOrdinaryWords: false)])
        XCTAssertEqual(find("deploy to Cuba Needs on Tuesday", "deploy to Kubernetes on Tuesday").map(\.written), ["Kubernetes"])
    }

    func testFindsTwoSeparateCorrections() {
        XCTAssertEqual(find("send hotel data to Cuba Needs every day", "send OTel data to Kubernetes every day").map(\.written),
                       ["OTel", "Kubernetes"])
    }

    // MARK: Ignoring other edits

    func testIgnoresRewrites() {
        XCTAssertEqual(find("send the traces to hotel", "send the traces to PagerDuty"), [])
        XCTAssertEqual(find("We send the traces to hotel every day", "Grafana gets everything we have"), [])
    }

    func testIgnoresOneOrdinaryWordSwappedForAnother() {
        XCTAssertEqual(find("meet on Tuesday", "meet on Thursday"), [])
        XCTAssertEqual(find("put it over their now", "put it over there now"), [])
    }

    func testIgnoresChangedDatesAndNumbers() {
        XCTAssertEqual(find("ship it on Sunday now", "ship it on Monday now"), [])
        XCTAssertEqual(find("ship release v1 today", "ship release v2 today"), [])
        XCTAssertEqual(find("order 15 of them", "order 50 of them"), [])
    }

    func testIgnoresCaseAndPunctuationChanges() {
        XCTAssertEqual(find("send it to grafana now", "send it to Grafana, now"), [])
    }

    func testIgnoresInsertionsAndDeletions() {
        XCTAssertEqual(find("send the traces", "send all the OTel traces"), [])
        XCTAssertEqual(find("send the hotel traces", "send the traces"), [])
    }

    func testIgnoresEditsOutsideThePastedText() {
        XCTAssertEqual(find("Send the traces.", "Old otel text. Send the traces.", before: "Old hotel text. Send the traces."), [])
    }

    // MARK: Locating the paste

    func testFindsThePasteInsideOtherText() {
        XCTAssertEqual(find("traces to hotel now", "Hi (traces to OTel now) bye", before: "Hi (traces to hotel now) bye").map(\.written),
                       ["OTel"])
    }

    func testIgnoresLineBreakDifferences() {
        XCTAssertEqual(find("send to\n\nhotel now", "send to\nOTel now", before: "send to\nhotel now").map(\.written), ["OTel"])
    }

    func testFindsNothingWhenThePasteIsNotThere() {
        XCTAssertEqual(find("send to hotel now", "x OTel", before: "x hotel"), [])
    }

    // MARK: Tracing back to the transcript

    func testUsesTheTranscribedWordsWhenFormattingChangedThem() {
        XCTAssertEqual(find("Call the useOffStore hook.", "Call the useAuthStore hook.", raw: "um call the use off store hook").map(\.heard),
                       ["use off store"])
    }

    func testIgnoresPuttingBackAWordTheDictionaryReplaced() {
        XCTAssertEqual(find("book the OTel now", "book the hotel now", raw: "book the hotel now"), [])
    }

    // MARK: Watch window

    func testWatchesForTwiceTheRecordingButAtLeastThirtySeconds() {
        XCTAssertEqual(CorrectionTracker.watchDuration(audioSeconds: 4), 30)
        XCTAssertEqual(CorrectionTracker.watchDuration(audioSeconds: 15), 30)
        XCTAssertEqual(CorrectionTracker.watchDuration(audioSeconds: 60), 120)
    }
}

final class CorrectionTrackerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 0)
    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }
    private func tracker() -> CorrectionTracker {
        CorrectionTracker(pasted: "send to hotel now", raw: "send to hotel now", isOrdinary: { $0.lowercased() != "otel" })
    }

    func testWaitsForThePasteToAppear() {
        var tracker = tracker()
        XCTAssertNil(tracker.observe("", at: at(0)))
        XCTAssertFalse(tracker.hasFoundPaste)
        XCTAssertNil(tracker.observe("send to hotel now", at: at(0.5)))
        XCTAssertTrue(tracker.hasFoundPaste)
    }

    func testReportsACorrectionOnceTheTextSettles() {
        var tracker = tracker()
        _ = tracker.observe("send to hotel now", at: at(0))
        XCTAssertNil(tracker.observe("send to OT now", at: at(1)))
        XCTAssertNil(tracker.observe("send to OTel now", at: at(1.5)))
        XCTAssertNil(tracker.observe("send to OTel now", at: at(2)))
        XCTAssertEqual(tracker.observe("send to OTel now", at: at(3.5))?.map(\.written), ["OTel"])
        XCTAssertNil(tracker.observe("send to OTel now", at: at(5)), "reported only once")
    }

    func testReportsAgainWhenTheCorrectionIsUndone() {
        var tracker = tracker()
        _ = tracker.observe("send to hotel now", at: at(0))
        _ = tracker.observe("send to OTel now", at: at(1))
        _ = tracker.observe("send to OTel now", at: at(3))
        _ = tracker.observe("send to hotel now", at: at(4))
        XCTAssertEqual(tracker.observe("send to hotel now", at: at(6)), [])
    }

    func testReportsStraightAwayWhenTheBoxIsCleared() {
        var tracker = tracker()
        _ = tracker.observe("send to hotel now", at: at(0))
        _ = tracker.observe("send to OTel now", at: at(1))
        XCTAssertEqual(tracker.observe("\n", at: at(1.2))?.map(\.written), ["OTel"])
        XCTAssertTrue(tracker.isFinished)
        XCTAssertNil(tracker.observe("something else", at: at(9)))
    }

    func testFinishReportsAnEditThatHadNotSettled() {
        var tracker = tracker()
        _ = tracker.observe("send to hotel now", at: at(0))
        _ = tracker.observe("send to OTel now", at: at(1))
        XCTAssertEqual(tracker.finish()?.map(\.written), ["OTel"])
        XCTAssertNil(tracker.finish())
    }
}
