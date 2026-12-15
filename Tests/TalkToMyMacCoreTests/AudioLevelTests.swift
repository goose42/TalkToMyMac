import XCTest
@testable import TalkToMyMacCore

final class AudioLevelTests: XCTestCase {

    /// A constant signal, whose RMS is its amplitude.
    private func constant(decibels: Float, count: Int = 100) -> [Float] {
        [Float](repeating: pow(10, decibels / 20), count: count)
    }

    func testDecibelsIsTheRMSLevel() {
        XCTAssertEqual(AudioLevel.decibels(constant(decibels: -40)[...]), -40, accuracy: 0.01)
    }

    func testDecibelsOfSilenceAndOfNothingIsTheLowestLevel() {
        XCTAssertEqual(AudioLevel.decibels([0, 0, 0]), -120, accuracy: 0.01)
        XCTAssertEqual(AudioLevel.decibels([]), -120, accuracy: 0.01)
    }

    func testStandardMeterSpansMinus50ToMinus10() {
        XCTAssertEqual(MeterRange.standard.levels(of: constant(decibels: -30), chunkSize: 100)[0], 0.5, accuracy: 0.01)
        XCTAssertEqual(MeterRange.standard.levels(of: constant(decibels: -55), chunkSize: 100), [0])
        XCTAssertEqual(MeterRange.standard.levels(of: constant(decibels: -5), chunkSize: 100), [1])
    }

    func testSensitiveMeterShowsAWhisperTheStandardOneMisses() {
        let whisper = constant(decibels: -52)
        XCTAssertEqual(MeterRange.standard.levels(of: whisper, chunkSize: 100), [0])
        XCTAssertGreaterThan(MeterRange.sensitive.levels(of: whisper, chunkSize: 100)[0], 0.2)
    }

    func testOneLevelPerChunkIncludingAPartialLastOne() {
        XCTAssertEqual(MeterRange.standard.levels(of: constant(decibels: -30, count: 250), chunkSize: 100).count, 3)
        XCTAssertEqual(MeterRange.standard.levels(of: [], chunkSize: 100), [])
    }
}
