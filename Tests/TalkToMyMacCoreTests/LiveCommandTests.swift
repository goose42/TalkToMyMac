#if canImport(FoundationModels)
import FoundationModels
import XCTest
@testable import TalkToMyMacCore

/// Opt in explicitly with TTM_TEST_TINYFISH_KEY. No live traffic in the ordinary test suite.
final class LiveCommandTests: XCTestCase {
    private struct LocalAnswer: AnswerGenerating {
        let provider = FormattingProvider.appleOnDevice

        func answer(input: String) async throws -> String {
            let session = LanguageModelSession(instructions: PromptLibrary.webSearch)
            return try await session.respond(to: input, options: GenerationOptions(
                temperature: WebSearchCommand.temperature, maximumResponseTokens: WebSearchCommand.maximumResponseTokens)).content
        }
    }

    func testLiveSearchAndLocalAnswer() async throws {
        guard let key = ProcessInfo.processInfo.environment["TTM_TEST_TINYFISH_KEY"] else {
            throw XCTSkip("Live TinyFish check is opt-in")
        }
        let command = WebSearchCommand(search: TinyFishSearchProvider(apiKey: key), generator: LocalAnswer())
        let result = try await command.run("What are the names of the two moons of Mars?") { _ in }
        XCTAssertFalse(result.sources.isEmpty)
        let answer = try XCTUnwrap(result.answer)
        XCTAssertTrue(answer.localizedCaseInsensitiveContains("Phobos"))
        XCTAssertTrue(answer.localizedCaseInsensitiveContains("Deimos"))
        XCTAssertTrue(answer.contains("["))
    }
}
#endif
