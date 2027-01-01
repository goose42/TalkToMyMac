import XCTest
@testable import TalkToMyMacCore

final class CommandTests: XCTestCase {
    func testCommandTakesOverHoldWithoutRestarting() {
        let recorder = MockRecorder()
        let controller = RecorderController(recorder: recorder, permissionChecker: MockPermissionChecker(),
                                            indicator: MockIndicator())
        XCTAssertEqual(controller.handle(.holdPressed), .started(.hold))
        XCTAssertEqual(controller.handle(.commandPressed), .becameCommand)
        XCTAssertEqual(controller.purpose, .command)
        XCTAssertEqual(controller.handle(.holdReleased), .ignored)
        XCTAssertEqual(controller.handle(.togglePressed), .ignored)
        XCTAssertEqual(controller.handle(.commandReleased), .stopped)
        XCTAssertEqual(controller.handle(.holdReleased), .ignored)
        XCTAssertEqual(recorder.startCallCount, 1)
        XCTAssertEqual(recorder.stopCallCount, 1)
        XCTAssertEqual(controller.handle(.holdPressed), .started(.hold))
        XCTAssertEqual(controller.purpose, .dictation)
    }

    func testChordEitherOrderAndReleaseOnce() {
        for first in [GlobalShortcut.Modifiers.function, .control] {
            for remaining in [GlobalShortcut.Modifiers.function, .control] {
                var chord = CommandChord()
                XCTAssertNil(chord.update(first, at: 0))
                XCTAssertEqual(chord.update([.control, .function], at: 0.1), .commandPressed)
                XCTAssertNil(chord.update([.control, .function], at: 0.2))
                XCTAssertEqual(chord.update(remaining, at: 1), .commandReleased)
                XCTAssertNil(chord.update([], at: 2))
            }
        }
    }

    func testTapDiscards() {
        var chord = CommandChord()
        XCTAssertEqual(chord.update([.function, .control], at: 0), .commandPressed)
        XCTAssertEqual(chord.update([], at: 0.1), .commandInterrupted)
    }

    func testSearchParsing() throws {
        let data = Data(#"{"results":[{"title":"A","url":"https://a.com","snippet":"abc"},{"title":"B","url":"https://a.com"},{"title":"C","url":"file:///etc"}]}"#.utf8)
        let hits = try TinyFishSearchProvider.parse(data)
        XCTAssertEqual(hits.map(\.title), ["A"])
        XCTAssertThrowsError(try TinyFishSearchProvider.parse(Data()))
        XCTAssertThrowsError(try TinyFishSearchProvider.parse(Data(#"{"results":[]}"#.utf8)))
    }
}

extension CommandTests {
    func testCommandDoesNotDeliverOrArchive() async {
        let sink = MockOutputSink()
        let archive = MockArchiver()
        let controller = RecorderController(recorder: MockRecorder(), permissionChecker: MockPermissionChecker(),
                                            indicator: MockIndicator(), transcriber: MockTranscriber(),
                                            outputSink: sink, archiver: archive)
        XCTAssertEqual(controller.handle(.commandPressed), .started(.hold))
        XCTAssertEqual(controller.handle(.commandReleased), .stopped)
        let text = await controller.transcribeQuestion(samples: [0.1], sampleRate: 16000)
        XCTAssertEqual(text, "hello world")
        XCTAssertEqual(sink.deliverCallCount, 0)
        XCTAssertEqual(archive.archiveCallCount, 0)
        XCTAssertEqual(controller.handle(.commandPressed), .started(.hold))
        XCTAssertEqual(controller.handle(.cancel), .discarded)
        XCTAssertEqual(controller.handle(.commandReleased), .ignored)
    }

    func testShortcutValidationAndInterruption() throws {
        let shortcut = GlobalShortcut.defaultCommand
        XCTAssertTrue(shortcut.usesFunctionKey)
        XCTAssertEqual(shortcut.validate(against: shortcut), .duplicate)
        XCTAssertNil(shortcut.validate(against: .defaultHold))
        XCTAssertEqual(try JSONDecoder().decode(GlobalShortcut.self, from: JSONEncoder().encode(shortcut)), shortcut)
        var state = CommandChord(modifiers: [.option])
        XCTAssertNil(state.update([.function, .control], at: 0))
        XCTAssertEqual(state.update([.function, .option], at: 1), .commandPressed)
        XCTAssertEqual(state.interrupt(), .commandInterrupted)
        XCTAssertNil(state.update([], at: 2))
    }

    func testCancelledDeadlineStopsImmediately() async {
        let task = Task {
            await withDeadline(.seconds(2)) {
                try? await Task.sleep(for: .seconds(1))
                return 1
            }
        }
        task.cancel()
        let result = await task.value
        XCTAssertNil(result)
    }

    private struct StubGenerator: AnswerGenerating {
        let provider = FormattingProvider.appleOnDevice
        let response: String
        func answer(input: String) async throws -> String {
            XCTAssertTrue(input.contains("[1] Example"))
            XCTAssertTrue(input.contains("Enriched"))
            XCTAssertLessThan(input.count, 4200)
            return response
        }
    }

    private var provider: TinyFishSearchProvider {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [StubSearchProtocol.self]
        return TinyFishSearchProvider(apiKey: "test", session: URLSession(configuration: config))
    }

    func testSearchAndCitations() async throws {
        for text in ["Summary [1]", "Summary [8]", ""] {
            let command = WebSearchCommand(search: provider, generator: StubGenerator(response: text))
            let result = try await command.run("C++ & Swift") { _ in }
            XCTAssertEqual(result.answer, text == "Summary [1]" ? text : nil)
            XCTAssertEqual(result.sources.count, 1)
            XCTAssertEqual(result.notice == nil, result.answer != nil)
        }
    }

    func testSearchFailures() async throws {
        for (query, expected) in [("401", SearchError.credentials), ("429", .rateLimit),
                                  ("500", .unavailable), ("timeout", .timeout)] {
            do {
                _ = try await provider.search(query)
                XCTFail("Expected failure")
            } catch let error as SearchError {
                XCTAssertEqual(error, expected)
            }
        }
    }
}

private final class StubSearchProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        let url = request.url!
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-API-Key"), "test")
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
        if query == "timeout" {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        let status = Int(query ?? "") ?? 200
        let body: String
        if url.host == "api.fetch.tinyfish.ai" {
            XCTAssertEqual(request.httpMethod, "POST")
            body = #"{"results":[{"url":"https://example.org","text":"Enriched\#(String(repeating: "a", count: 8000))"}]}"#
        } else {
            XCTAssertEqual(url.host, "api.search.tinyfish.ai")
            if status == 200 { XCTAssertEqual(query, "C++ & Swift") }
            body = #"{"results":[{"url":"https://example.org","title":"Example","snippet":"Short"}]}"#
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}
