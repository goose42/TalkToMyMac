import XCTest
@testable import TalkToMyMacCore

final class TranscriberMessageTests: XCTestCase {

    func testRequestsSurviveTheTrip() throws {
        let requests: [TranscriberRequest] = [
            .download(modelID: "m", directory: "/tmp/Models/m"),
            .load(modelID: "m", directory: "/tmp/Models/m"),
            .transcribe(id: "r1", samplesPath: "/tmp/r1.f32", language: "en"),
            .transcribe(id: "r2", samplesPath: "/tmp/r2.f32", language: nil),
        ]
        for request in requests {
            XCTAssertEqual(try TranscriberRequest(line: request.line()), request)
        }
    }

    func testEventsSurviveTheTrip() throws {
        let events: [TranscriberEvent] = [
            .downloadProgress(0.5), .downloaded, .loaded(seconds: 1.5),
            .transcribed(id: "r1", text: "hello", seconds: 0.1), .failed(message: "no model"),
        ]
        for event in events {
            XCTAssertEqual(try TranscriberEvent(line: event.line()), event)
        }
    }

    /// Messages are split on newlines, so text containing one mustn't break a message in two.
    func testAMessageIsAlwaysOneLine() throws {
        let event = TranscriberEvent.transcribed(id: "r", text: "one\ntwo\u{2028}three", seconds: 1)
        XCTAssertFalse(try event.line().contains(where: \.isNewline))
        XCTAssertEqual(try TranscriberEvent(line: event.line()), event)
    }

    func testGarbageIsRejected() {
        XCTAssertThrowsError(try TranscriberEvent(line: "not json"))
    }
}
