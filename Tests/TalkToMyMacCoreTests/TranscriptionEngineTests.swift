import XCTest
@testable import TalkToMyMacCore

final class TranscriptionEngineTests: XCTestCase {

    // Raw values and model IDs are persisted (UserDefaults, the metrics table), so they
    // must never change.
    func testRawValuesAreStable() {
        XCTAssertEqual(TranscriptionEngine.appleOnDevice.rawValue, "appleOnDevice")
        XCTAssertEqual(TranscriptionEngine.parakeetTDTv3.rawValue, "parakeetTDTv3")
    }

    func testModelIDsAreStable() {
        XCTAssertEqual(TranscriptionEngine.appleOnDevice.modelID, "apple-on-device")
        XCTAssertEqual(TranscriptionEngine.parakeetTDTv3.modelID, "parakeet-tdt-0.6b-v3")
    }

    func testDefaultIsApple() {
        XCTAssertEqual(TranscriptionEngine.default, .appleOnDevice)
    }

    func testOnlyApplesModelIsNotExternal() {
        XCTAssertEqual(TranscriptionEngine.allCases.filter { !$0.isExternal }, [.appleOnDevice])
    }

    func testEveryComparisonModelCanBeUsedForDictation() {
        XCTAssertEqual(TranscriptionEngine.allCases.map(\.model), ComparisonModel.all)
    }

    /// Newer engines are saved under their model's ID.
    func testOtherEnginesAreSavedByModelID() {
        for engine in TranscriptionEngine.allCases where ![.appleOnDevice, .parakeetTDTv3].contains(engine) {
            XCTAssertEqual(engine.rawValue, engine.modelID)
        }
    }

    // MARK: language

    func testChosenLanguageIsPassedOn() {
        XCTAssertEqual(TranscriptionEngine.parakeetTDTv3.language(chosen: .german, system: "en"), "de")
        XCTAssertEqual(TranscriptionEngine.whisperLargeV3.language(chosen: .german, system: "en"), "de")
    }

    func testAutomaticLetsTheModelDetectTheLanguage() {
        XCTAssertNil(TranscriptionEngine.parakeetTDTv3.language(chosen: nil, system: "fr"))
        XCTAssertNil(TranscriptionEngine.whisperLargeV3.language(chosen: nil, system: "fr"))
    }

    func testAutomaticUsesTheMacsLanguageWhenTheModelCannotDetectOne() {
        XCTAssertEqual(TranscriptionEngine.cohereTranscribe.language(chosen: nil, system: "fr"), "fr")
        XCTAssertEqual(TranscriptionEngine.cohereTranscribe.language(chosen: .german, system: "fr"), "de")
        XCTAssertEqual(TranscriptionEngine.cohereTranscribe.language(chosen: nil, system: nil), "en")
    }

    func testEnglishOnlyModelsIgnoreTheChoice() {
        XCTAssertEqual(TranscriptionEngine.parakeetTDTv2.language(chosen: .german, system: "fr"), "en")
        XCTAssertEqual(TranscriptionEngine.parakeetRNNT.language(chosen: nil, system: "fr"), "en")
    }

    func testAppleUsesItsOwnLanguage() {
        XCTAssertNil(TranscriptionEngine.appleOnDevice.language(chosen: .german, system: "fr"))
    }

    // MARK: invented speech

    /// Given silence, Cohere writes "Thank you." and Whisper "you".
    func testShortResultsFromModelsThatInventSpeechAreDoubted() {
        XCTAssertTrue(TranscriptionEngine.cohereTranscribe.mayHaveInvented("Thank you."))
        XCTAssertTrue(TranscriptionEngine.whisperLargeV3Turbo.mayHaveInvented("Subtitles by the Amara.org community"))
        XCTAssertFalse(TranscriptionEngine.cohereTranscribe.mayHaveInvented("Thank you for sending the report over."))
    }

    func testParakeetAndAppleHearNothingInSilence() {
        for engine in [TranscriptionEngine.appleOnDevice, .parakeetTDTv3, .parakeetUltra, .parakeetTDTv2] {
            XCTAssertFalse(engine.mayHaveInvented("Thank you."), engine.rawValue)
        }
    }

    // MARK: deadline

    /// The slowest model runs at 18 times real time, so this only ends a transcription that's stuck.
    func testDeadlineGrowsWithTheRecording() {
        XCTAssertEqual(TranscriptionDeadline.timeout(audioSeconds: 0), .seconds(10))
        XCTAssertEqual(TranscriptionDeadline.timeout(audioSeconds: 60), .seconds(40))
    }

    func testEngineForModelIDRoundTrips() {
        for engine in TranscriptionEngine.allCases {
            XCTAssertEqual(TranscriptionEngine(modelID: engine.modelID), engine)
        }
        XCTAssertNil(TranscriptionEngine(modelID: "unknown"))
    }

    // MARK: resolve

    func testResolveUsesAppleWhenAppleSelected() {
        XCTAssertEqual(TranscriptionEngine.resolve(selected: .appleOnDevice, externalState: .ready), .appleOnDevice)
    }

    func testResolveUsesExternalModelOnceReady() {
        XCTAssertEqual(TranscriptionEngine.resolve(selected: .parakeetTDTv3, externalState: .ready), .parakeetTDTv3)
    }

    func testResolveFallsBackToAppleUntilExternalModelIsReady() {
        let notReady: [ExternalModelState] = [.notDownloaded, .downloading, .downloaded, .loading, .failed("boom")]
        for state in notReady {
            XCTAssertEqual(TranscriptionEngine.resolve(selected: .parakeetTDTv3, externalState: state),
                           .appleOnDevice, "\(state)")
        }
    }

    // MARK: ExternalModelState

    func testIsOnDisk() {
        XCTAssertFalse(ExternalModelState.notDownloaded.isOnDisk)
        XCTAssertFalse(ExternalModelState.downloading.isOnDisk)
        XCTAssertTrue(ExternalModelState.downloaded.isOnDisk)
        XCTAssertTrue(ExternalModelState.loading.isOnDisk)
        XCTAssertTrue(ExternalModelState.ready.isOnDisk)
        XCTAssertFalse(ExternalModelState.failed("x").isOnDisk)
    }
}
