import Foundation

/// Brings quiet speech, such as a whisper, up to a normal level before it's transcribed.
///
/// Removes low rumble, then applies one gain to the whole clip, so the speech keeps its
/// natural dynamics. Clips that are already loud enough, or that hold only steady noise, come
/// back untouched: amplified room noise can make a speech model invent words.
public final class AudioLeveler: AudioDenoising {
    /// The level speech is raised to.
    static let targetDecibels: Float = -20
    static let maximumBoost: Float = 30
    /// Speech at or above this is ordinary and left alone; whispers are usually well below it.
    static let quietThreshold: Float = -35
    /// How far the loud parts must stand out from the quiet ones to count as speech.
    static let minimumSpread: Float = 6
    /// How many 20 ms frames must stand out that much; a click or key press fills only a few.
    static let minimumSpeechFrames = 8
    /// Below this a frame is digital silence (a microphone starting up), not room noise.
    static let digitalSilence: Float = -90
    /// Voices, and especially whispers, have almost nothing below this many Hz.
    static let rumbleCutoff = 100.0
    /// Samples above this are squeezed into the space left below full scale.
    static let limiterKnee: Float = 0.8

    private let isEnabled: () -> Bool

    /// `isEnabled` is read for each recording.
    public init(isEnabled: @escaping () -> Bool) {
        self.isEnabled = isEnabled
    }

    public func denoise(samples: [Float], sampleRate: Double) -> [Float] {
        isEnabled() ? Self.level(samples, sampleRate: sampleRate) : samples
    }

    static func level(_ samples: [Float], sampleRate: Double) -> [Float] {
        guard !samples.isEmpty, sampleRate > 0 else { return samples }
        let filtered = Biquad.highPass(cutoff: rumbleCutoff, sampleRate: sampleRate).process(samples)
        guard let speech = speechLevel(of: filtered, sampleRate: sampleRate), speech < quietThreshold
        else { return samples }
        let gain = pow(10, min(targetDecibels - speech, maximumBoost) / 20)
        return filtered.map { limit($0 * gain) }
    }

    /// Level of the louder 20 ms frames, or nil if too few stand out from the quieter ones.
    /// Percentiles rather than extremes, so a click or key press doesn't count as speech.
    private static func speechLevel(of samples: [Float], sampleRate: Double) -> Float? {
        let frame = max(Int(sampleRate * 0.02), 1)
        let levels = stride(from: 0, to: samples.count, by: frame)
            .map { AudioLevel.decibels(samples[$0..<min($0 + frame, samples.count)]) }
            .filter { $0 > digitalSilence }
            .sorted()
        guard !levels.isEmpty else { return nil }
        func percentile(_ p: Double) -> Float { levels[Int(Double(levels.count - 1) * p)] }
        let threshold = percentile(0.1) + minimumSpread
        guard levels.count(where: { $0 >= threshold }) >= minimumSpeechFrames else { return nil }
        return percentile(0.95)
    }

    /// Rounds off peaks so none goes past full scale, leaving everything below the knee as is.
    private static func limit(_ sample: Float) -> Float {
        let size = abs(sample)
        guard size > limiterKnee else { return sample }
        let room = 1 - limiterKnee
        let limited = limiterKnee + room * tanh((size - limiterKnee) / room)
        return sample < 0 ? -limited : limited
    }
}
