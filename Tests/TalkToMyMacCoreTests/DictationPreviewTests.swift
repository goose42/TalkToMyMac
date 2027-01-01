import XCTest
@testable import TalkToMyMacCore

final class DictationPreviewTests: XCTestCase {
    func testEarlyRequestsFollowFirstSoundEvenAfterSilence() {
        var preview = DictationPreview()
        XCTAssertNil(preview.nextRange(count: 800, sampleRate: 100))
        preview.noteSound(at: 800, sampleRate: 100)
        preview.noteSound(at: 820, sampleRate: 100)
        XCTAssertNil(preview.nextRange(count: 834, sampleRate: 100))
        XCTAssertEqual(preview.nextRange(count: 835, sampleRate: 100), 785..<835)
        XCTAssertNil(preview.nextRange(count: 889, sampleRate: 100))
        XCTAssertEqual(preview.nextRange(count: 890, sampleRate: 100), 785..<890)
        XCTAssertEqual(preview.nextRange(count: 1000, sampleRate: 100), 785..<1000)
        XCTAssertNil(preview.nextRange(count: 1199, sampleRate: 100))
        XCTAssertEqual(preview.nextRange(count: 1200, sampleRate: 100), 785..<1200)
    }

    func testUsesTwoSecondsOfNewAudioAndBoundsContext() {
        var preview = DictationPreview()
        preview.noteSound(at: 0, sampleRate: 10)
        XCTAssertEqual(preview.nextRange(count: 20, sampleRate: 10), 0..<20)
        XCTAssertNil(preview.nextRange(count: 39, sampleRate: 10))
        XCTAssertEqual(preview.nextRange(count: 40, sampleRate: 10), 0..<40)
        XCTAssertEqual(preview.nextRange(count: 105, sampleRate: 10), 0..<60)
        XCTAssertEqual(preview.nextRange(count: 105, sampleRate: 10), 60..<105)
        XCTAssertNil(preview.nextRange(count: 105, sampleRate: 10))
    }

    func testLateUpdatesStillFinishAtChunkBoundary() {
        var preview = DictationPreview()
        preview.noteSound(at: 0, sampleRate: 10)
        XCTAssertEqual(preview.nextRange(count: 23, sampleRate: 10), 0..<23)
        XCTAssertEqual(preview.nextRange(count: 46, sampleRate: 10), 0..<46)
        XCTAssertFalse(preview.complete)
        XCTAssertEqual(preview.nextRange(count: 60, sampleRate: 10), 0..<60)
        XCTAssertTrue(preview.complete)
        XCTAssertEqual(preview.nextRange(count: 80, sampleRate: 10), 60..<80)
    }

    func testPreviewExpandsRepeatedlyAndRemeasuresAfterWrapping() {
        var layout = DictationPreviewLayout()
        let limit = CGSize(width: 420, height: 110)
        layout.fit(limit: limit) { _ in 32 }
        XCTAssertEqual(layout.size, CGSize(width: 280, height: 68))
        layout.fit(limit: limit) { width in width < 350 ? 80 : 48 }
        XCTAssertEqual(layout.size, CGSize(width: 403, height: 98))
        layout.fit(limit: limit) { _ in 160 }
        XCTAssertEqual(layout.size, limit)
        layout.fit(limit: limit) { _ in 16 }
        XCTAssertEqual(layout.size, limit)
    }

    func testDefaultShowsLatestSentenceIncludingUnfinishedSpeech() {
        let mode = DictationPreviewMode(stored: nil)
        XCTAssertEqual(mode, .latestSentence)
        XCTAssertEqual(mode.text(from: "Done. What next?"), "What next?")
        XCTAssertEqual(mode.text(from: "Done. Still talking"), "Still talking")
        XCTAssertEqual(mode.text(from: "no punctuation yet"), "no punctuation yet")
        XCTAssertEqual(mode.text(from: ""), "")
        XCTAssertFalse(mode.expands)
    }

    func testFullPreviewPreservesEarlierSentences() {
        let mode = DictationPreviewMode(stored: "entireDictation")
        XCTAssertEqual(mode.text(from: "Done. Still talking"), "Done. Still talking")
        XCTAssertTrue(mode.expands)
    }

    func testCompletedChunksStayWhilePartialTextIsRevised() {
        var transcript = PreviewTranscript()
        XCTAssertEqual(transcript.update("one", complete: false), "one")
        XCTAssertEqual(transcript.update("one two", complete: true), "one two")
        XCTAssertEqual(transcript.update("three", complete: false), "one two three")
        XCTAssertEqual(transcript.update("three four", complete: true), "one two three four")
    }
}
