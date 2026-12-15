import XCTest
@testable import TalkToMyMacCore

final class AudioLevelerTests: XCTestCase {

    private let sampleRate = 16_000.0

    /// White noise in bursts, like whispered words, over a much quieter noise floor.
    private func whisper(decibels: Double, floor: Double = -80, seconds: Double = 2) -> [Float] {
        var generator = SplitMix64(seed: 7)
        return (0..<Int(sampleRate * seconds)).map { i in
            let speaking = Int(Double(i) / sampleRate / 0.25) % 2 == 1
            // Uniform noise in [-a, a] has RMS a/√3.
            let amplitude = pow(10, (speaking ? decibels : floor) / 20) * 3.0.squareRoot()
            return Float((generator.nextUnit() * 2 - 1) * amplitude)
        }
    }

    /// Level of the second burst, 0.75–1 s in, away from its edges.
    private func burstLevel(_ samples: [Float]) -> Float {
        AudioLevel.decibels(samples[Int(sampleRate * 0.8)..<Int(sampleRate * 0.95)])
    }

    private func level(_ samples: [Float]) -> [Float] {
        AudioLeveler.level(samples, sampleRate: sampleRate)
    }

    func testRaisesAWhisperToTheTarget() {
        XCTAssertEqual(burstLevel(level(whisper(decibels: -45))), AudioLeveler.targetDecibels, accuracy: 1.5)
    }

    func testBoostIsCapped() {
        let input = whisper(decibels: -65, floor: -85)
        XCTAssertEqual(burstLevel(level(input)) - burstLevel(input), AudioLeveler.maximumBoost, accuracy: 1.5)
    }

    func testLeavesNormalSpeechUntouched() {
        let input = whisper(decibels: -15)
        XCTAssertEqual(level(input), input)
    }

    func testLeavesOrdinarySpeechBelowTheTargetUntouched() {
        let input = whisper(decibels: -30)
        XCTAssertEqual(level(input), input)
    }

    func testAClickInAVeryShortClipIsNotMistakenForSpeech() {
        var input = whisper(decibels: -60, floor: -60, seconds: 0.4)
        for i in 3_200..<3_840 { input[i] *= 10 }  // 40 ms, 20 dB louder
        XCTAssertEqual(level(input), input)
    }

    func testBoostsAShortWhisperedWord() {
        let input = whisper(decibels: -45, seconds: 0.5)
        XCTAssertNotEqual(level(input), input)
    }

    func testLeavesSteadyRoomNoiseUntouched() {
        let input = whisper(decibels: -55, floor: -55)
        XCTAssertEqual(level(input), input)
    }

    func testDigitalSilenceBeforeRoomNoiseIsNotMistakenForSpeech() {
        let input = [Float](repeating: 0, count: 8_000) + whisper(decibels: -55, floor: -55)
        XCTAssertEqual(level(input), input)
    }

    func testRumbleDoesNotHideAWhisper() {
        let rumble = (0..<Int(sampleRate * 2)).map { Float(0.1 * sin(2 * .pi * 20 * Double($0) / sampleRate)) }
        let output = level(zip(whisper(decibels: -45), rumble).map { $0 + $1 })
        XCTAssertGreaterThan(burstLevel(output), -30)
    }

    func testAClickNeitherClipsNorPreventsTheBoost() {
        var input = whisper(decibels: -45)
        input[100] = 0.9
        let output = level(input)
        XCTAssertLessThanOrEqual(output.map(abs).max()!, 1)
        XCTAssertEqual(burstLevel(output), AudioLeveler.targetDecibels, accuracy: 1.5)
    }

    func testEmptyVeryShortAndSilentClipsAreUntouched() {
        XCTAssertEqual(level([]), [])
        XCTAssertEqual(level([0.01, 0.02]), [0.01, 0.02])
        let silence = [Float](repeating: 0, count: 16_000)
        XCTAssertEqual(level(silence), silence)
    }

    func testOnlyRunsWhileEnabled() {
        var enabled = false
        let leveler = AudioLeveler(isEnabled: { enabled })
        let input = whisper(decibels: -45)
        XCTAssertEqual(leveler.denoise(samples: input, sampleRate: sampleRate), input)
        enabled = true
        XCTAssertNotEqual(leveler.denoise(samples: input, sampleRate: sampleRate), input)
    }
}
