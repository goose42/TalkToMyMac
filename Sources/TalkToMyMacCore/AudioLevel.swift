import Foundation

/// How loud audio is, in dBFS: 0 is the loudest a sample can be, quieter is more negative.
public enum AudioLevel {
    /// Reported for digital silence, which would otherwise be minus infinity.
    public static let silence: Float = -120

    /// RMS level of `samples`.
    public static func decibels(_ samples: ArraySlice<Float>) -> Float {
        guard !samples.isEmpty else { return silence }
        let meanSquare = samples.reduce(0) { $0 + $1 * $1 } / Float(samples.count)
        return 10 * log10(max(meanSquare, 1e-12))
    }
}

/// The loudness span the live waveform draws, from flat to full height.
public struct MeterRange: Equatable, Sendable {
    public let floor: Float
    public let ceiling: Float

    /// Roughly silence to loud speech.
    public static let standard = MeterRange(floor: -50, ceiling: -10)
    /// Reaches low enough to show a whisper; normal speech fills most of the height.
    public static let sensitive = MeterRange(floor: -65, ceiling: -20)

    /// Level of each `chunkSize` run of samples, mapped from this range onto 0…1.
    public func levels(of samples: [Float], chunkSize: Int) -> [Float] {
        stride(from: 0, to: samples.count, by: chunkSize).map { start in
            let decibels = AudioLevel.decibels(samples[start..<min(start + chunkSize, samples.count)])
            return min(max((decibels - floor) / (ceiling - floor), 0), 1)
        }
    }
}
