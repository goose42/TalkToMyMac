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
}
