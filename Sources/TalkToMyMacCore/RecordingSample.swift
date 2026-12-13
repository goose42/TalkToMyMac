/// Picks the recordings a comparison replays: a random percentage of the collection. The pick
/// is made once per comparison and both models transcribe exactly that list.
public enum RecordingSample {
    /// How many of `total` recordings `percentage` comes to; at least one if there are any.
    public static func count(percentage: Int, of total: Int) -> Int {
        guard total > 0 else { return 0 }
        let exact = Double(total) * Double(min(max(percentage, 0), 100)) / 100
        return max(1, Int(exact.rounded()))
    }

    /// Depends only on the set of `ids` and the seed, not on the order `ids` arrive in. With the
    /// same seed, a higher percentage adds to a lower one's pick.
    public static func pick(from ids: [String], percentage: Int, seed: UInt64) -> [String] {
        var generator = SplitMix64(seed: seed)
        var pool = ids.sorted()
        let count = count(percentage: percentage, of: pool.count)
        // A partial Fisher–Yates shuffle.
        for index in 0..<count {
            pool.swapAt(index, Int.random(in: index..<pool.count, using: &generator))
        }
        return Array(pool.prefix(count))
    }
}
