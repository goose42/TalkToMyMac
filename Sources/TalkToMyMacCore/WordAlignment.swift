import Foundation

/// Lines up two transcripts of the same recording word by word and marks the words that
/// differ, for highlighting them side by side.
public struct WordAlignment: Equatable, Sendable {
    public enum Mode: String, Sendable {
        /// Any difference counts, as in `WordDiff`.
        case exact
        /// Capitalisation and punctuation are ignored, leaving only what was heard differently.
        case wordsOnly
    }

    public struct Word: Equatable, Sendable {
        public let text: String
        public let isChanged: Bool
    }

    public let first: [Word]
    public let second: [Word]
    /// Fewest word substitutions, insertions and deletions that turn one into the other.
    public let changes: Int
    /// Words in the longer transcript: the most `changes` could be.
    public let wordCount: Int

    /// Share of the words that differ, from 0 to 1.
    public var rate: Double { wordCount == 0 ? 0 : Double(changes) / Double(wordCount) }

    public init(_ first: String, _ second: String, mode: Mode) {
        let a = Self.tokens(first, mode), b = Self.tokens(second, mode)
        // Standalone punctuation has no key in `wordsOnly` mode: it's shown but not compared.
        let aWords = a.indices.filter { !a[$0].key.isEmpty }, bWords = b.indices.filter { !b[$0].key.isEmpty }
        let m = aWords.count, n = bWords.count

        // distance[i][j], flattened: edits between the first i words of `a` and j of `b`.
        let width = n + 1
        var distance = [Int](repeating: 0, count: (m + 1) * width)
        for j in 0...n { distance[j] = j }
        for i in 0..<m {
            distance[(i + 1) * width] = i + 1
            for j in 0..<n {
                let same = a[aWords[i]].key == b[bWords[j]].key
                distance[(i + 1) * width + j + 1] = min(distance[i * width + j] + (same ? 0 : 1),
                                                        distance[i * width + j + 1] + 1,
                                                        distance[(i + 1) * width + j] + 1)
            }
        }

        // Walk back from the end to find which words matched.
        var aChanged = Set(aWords), bChanged = Set(bWords)
        var i = m, j = n
        while i > 0, j > 0 {
            let here = distance[i * width + j], diagonal = distance[(i - 1) * width + j - 1]
            if a[aWords[i - 1]].key == b[bWords[j - 1]].key, here == diagonal {
                aChanged.remove(aWords[i - 1])
                bChanged.remove(bWords[j - 1])
                i -= 1; j -= 1
            } else if here == diagonal + 1 {
                i -= 1; j -= 1
            } else if here == distance[(i - 1) * width + j] + 1 {
                i -= 1
            } else {
                j -= 1
            }
        }

        self.first = a.indices.map { Word(text: a[$0].text, isChanged: aChanged.contains($0)) }
        self.second = b.indices.map { Word(text: b[$0].text, isChanged: bChanged.contains($0)) }
        changes = distance[m * width + n]
        wordCount = max(m, n)
    }

    /// Each word with the key it's compared by.
    private static func tokens(_ text: String, _ mode: Mode) -> [(text: String, key: String)] {
        WordDiff.words(in: text).map { word in
            (String(word), mode == .exact ? String(word) : key(for: word))
        }
    }

    /// Lowercased, with surrounding punctuation dropped. Punctuation inside a word ("3.5") and
    /// symbols that are spoken ("5%") stay.
    private static func key(for word: Substring) -> String {
        let trimmed = word.drop(while: ignorable.contains)
        let end = trimmed.lastIndex { !ignorable.contains($0) }
        guard let end else { return "" }
        return trimmed[...end].lowercased().replacingOccurrences(of: "’", with: "'")
    }

    private static let ignorable: Set<Character> = Set(".,!?;:…\"'“”‘’«»()[]{}-–—¿¡")
}
