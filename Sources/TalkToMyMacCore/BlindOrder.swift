/// Which model's transcript is shown first while judging without names. Shuffled per recording,
/// so a position says nothing about the model, but always the same for a given recording, so
/// it doesn't flip when the window is reopened.
public enum BlindOrder {
    public static func showsAFirst(recordingID: String, seed: UInt64) -> Bool {
        var generator = SplitMix64(seed: seed ^ hash(recordingID))
        return generator.next() >> 63 == 0
    }

    /// 64-bit FNV-1a. Swift's own `Hasher` gives different values on every launch.
    static func hash(_ text: String) -> UInt64 {
        text.utf8.reduce(0xcbf2_9ce4_8422_2325) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
    }
}
