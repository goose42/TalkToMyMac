/// Decides how to raise a microphone's own input volume for a recording. Unlike boosting the
/// samples afterwards, this can lift a whisper above noise added later in the signal chain.
public enum InputGain {
    /// New values for the volume controls in `current` (0…1, keyed by CoreAudio element) that
    /// aren't at full yet. The keys are also the controls to put back afterwards.
    public static func changes(current: [UInt32: Float]) -> [UInt32: Float] {
        current.filter { $0.value < 1 }.mapValues { _ in 1 }
    }
}
