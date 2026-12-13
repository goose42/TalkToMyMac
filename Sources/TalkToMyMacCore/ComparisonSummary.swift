/// What two models made of one recording. Empty text means a model heard nothing.
public struct TranscriptPair: Identifiable, Equatable, Sendable {
    public let id: String
    public let a: String
    public let b: String

    public init(id: String, a: String, b: String) {
        self.id = id
        self.a = a
        self.b = b
    }
}

/// The user's judgement of one recording. Raw values are saved.
public enum ComparisonVerdict: String, CaseIterable, Sendable {
    case a, b, tie, neither
}

/// How much two models disagree over a set of recordings. This says nothing about which is
/// right: there's no reference transcript, which is what the user's verdicts are for.
public struct ComparisonSummary: Equatable, Sendable {
    public struct Entry: Identifiable, Equatable, Sendable {
        public let id: String
        public let changes: Int
        public let rate: Double
    }

    /// Every recording, the most differing words first.
    public let ranked: [Entry]
    /// Differing words as a share of all words; nil if there are no words to compare.
    public let disagreement: Double?

    public var differingCount: Int { ranked.count { $0.changes > 0 } }

    public init(pairs: [TranscriptPair], mode: WordAlignment.Mode) {
        var changes = 0, words = 0
        let entries = pairs.map { pair in
            let alignment = WordAlignment(pair.a, pair.b, mode: mode)
            changes += alignment.changes
            words += alignment.wordCount
            return Entry(id: pair.id, changes: alignment.changes, rate: alignment.rate)
        }
        // `sorted` is stable, so equal recordings keep their order.
        ranked = entries.sorted { $0.changes > $1.changes }
        disagreement = words == 0 ? nil : Double(changes) / Double(words)
    }
}

/// How many recordings went to each verdict.
public struct VerdictTally: Equatable, Sendable {
    public let a: Int
    public let b: Int
    public let tie: Int
    public let neither: Int

    public var total: Int { a + b + tie + neither }

    public init(_ verdicts: some Sequence<ComparisonVerdict>) {
        let counts = Dictionary(verdicts.map { ($0, 1) }, uniquingKeysWith: +)
        a = counts[.a, default: 0]
        b = counts[.b, default: 0]
        tie = counts[.tie, default: 0]
        neither = counts[.neither, default: 0]
    }
}
