import XCTest
@testable import TalkToMyMacCore

final class ComparisonModelTests: XCTestCase {

    func testIDsAreUniqueAndLookUpTheirModel() {
        XCTAssertEqual(Set(ComparisonModel.all.map(\.id)).count, ComparisonModel.all.count)
        for model in ComparisonModel.all {
            XCTAssertEqual(ComparisonModel(id: model.id), model)
        }
        XCTAssertNil(ComparisonModel(id: "unknown"))
    }

    /// The IDs are what the history stores, so a saved transcript can name its model.
    func testEveryDictationEngineIsAComparisonModel() {
        for engine in TranscriptionEngine.allCases {
            XCTAssertEqual(ComparisonModel(id: engine.modelID)?.name, engine.displayName)
        }
    }

    func testDownloadableModelsSayWhereTheyLiveAndHowBigTheyAre() {
        for model in ComparisonModel.all where model.runtime != .appleSpeech {
            XCTAssertNotNil(model.folderName, model.id)
            XCTAssertNotNil(model.downloadBytes, model.id)
            XCTAssertFalse(model.requiredFiles.isEmpty, model.id)
        }
        XCTAssertNil(ComparisonModel.apple.folderName)
    }

    func testDefaultOpponentIsNeverTheModelItself() {
        for model in ComparisonModel.all {
            XCTAssertNotEqual(ComparisonModel.defaultOpponent(for: model), model)
        }
    }

    func testMLXModelsArePinnedToOneRevision() {
        let models = ComparisonModel.all.filter { $0.runtime == .mlx }
        XCTAssertEqual(models.count, 11)
        for model in models {
            // A branch name would let the files change between two comparisons.
            XCTAssertNotNil(model.source?.revision.wholeMatch(of: /[0-9a-f]{40}/), model.id)
            XCTAssertTrue(model.requiredFiles.contains("config.json"), model.id)
            XCTAssertEqual(model.requiredFiles.filter { $0.hasSuffix(".safetensors") }.count, 1, model.id)
        }
        XCTAssertEqual(Set(models.map(\.folderName)).count, models.count)
    }

    /// Cohere's first model has no language detection: without one it assumes English.
    func testOnlyTheFirstCohereNeedsALanguage() {
        XCTAssertEqual(ComparisonModel.all.filter(\.needsLanguage), [.cohereTranscribe])
    }

    func testEnglishOnlyModels() {
        XCTAssertEqual(ComparisonModel.all.filter(\.isEnglishOnly), [.parakeetV2, .parakeetRNNT])
    }

    func testWarnsOnlyWhenAModelWouldTakeMostOfTheMemory() {
        let gigabyte: Int64 = 1 << 30
        XCTAssertTrue(ComparisonModel.graniteSpeech.isHeavy(forMemory: 16 * gigabyte))
        XCTAssertFalse(ComparisonModel.graniteSpeech.isHeavy(forMemory: 48 * gigabyte))
        XCTAssertFalse(ComparisonModel.whisperLargeV3Turbo.isHeavy(forMemory: 8 * gigabyte))
        XCTAssertFalse(ComparisonModel.apple.isHeavy(forMemory: 8 * gigabyte))
        for model in ComparisonModel.all where model.runtime == .mlx {
            XCTAssertNotNil(model.memoryBytes, model.id)
        }
    }
}
