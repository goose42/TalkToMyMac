import Foundation

/// A mis-heard word the user fixed by hand after a dictation was pasted, worth offering to add
/// to the dictionary.
public struct PasteCorrection: Equatable, Sendable {
    /// What the speech model wrote, e.g. "hotel".
    public let heard: String
    /// What the user changed it to, e.g. "OTel".
    public let written: String
    /// Whether `heard` is made only of ordinary words, so always replacing it could also change
    /// dictations that really mean it.
    public let replacesOrdinaryWords: Bool

    public init(heard: String, written: String, replacesOrdinaryWords: Bool) {
        self.heard = heard
        self.written = written
        self.replacesOrdinaryWords = replacesOrdinaryWords
    }

    /// Identifies the pair regardless of case, for remembering which ones to stop offering.
    public var key: String { "\(heard.lowercased()) → \(written.lowercased())" }

    private static let maxWords = 3
    private static let maxHeardWords = 4
    private static let minSimilarity = 0.5
    /// Larger edits are rewrites, and not worth the quadratic comparison.
    private static let maxEditedWords = 400

    /// Finds corrections to `pasted` by comparing the text box right after the paste (`before`)
    /// with how it reads now (`after`). Only a few words swapped for something that sounds alike
    /// count; rewording, case and punctuation fixes, and edits elsewhere in the box don't.
    /// `raw` is the transcript `pasted` was made from: formatting may have changed a word since it
    /// was heard, and the dictionary matches what was heard. `isOrdinary` says whether a word is in
    /// a normal dictionary.
    public static func find(pasted: String, raw: String, before: String, after: String,
                            isOrdinary: (String) -> Bool) -> [PasteCorrection] {
        let old = words(before), new = words(after), pastedWords = words(pasted)
        guard let range = locate(pastedWords, in: old) else { return [] }
        return hunks(from: old, to: new).compactMap { hunk in
            guard hunk.old.lowerBound >= range.lowerBound, hunk.old.upperBound <= range.upperBound,
                  (1...maxWords).contains(hunk.old.count), (1...maxWords).contains(hunk.new.count) else { return nil }
            let original = PronunciationProbe.normalize(old[hunk.old].joined(separator: " "))
            let offset = hunk.old.lowerBound - range.lowerBound
            guard let written = trimmed(new[hunk.new].joined(separator: " ")),
                  let heard = transcribed(original, at: offset..<(offset + hunk.old.count), of: pasted, raw: raw),
                  heard.caseInsensitiveCompare(written) != .orderedSame,
                  similarity(heard, written) >= minSimilarity else { return nil }
            func isCommon(_ word: String) -> Bool { dateWords.contains(word.lowercased()) || isOrdinary(word) }
            let heardIsOrdinary = words(heard).allSatisfy(isCommon)
            guard !(heardIsOrdinary && words(written).allSatisfy(isCommon)),
                  !differOnlyInDigits(heard, written) else { return nil }
            return PasteCorrection(heard: heard, written: written, replacesOrdinaryWords: heardIsOrdinary)
        }
    }

    /// Weekdays and months, which people change their minds about and spell checkers only know
    /// capitalized.
    private static let dateWords: Set<String> = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        return Set((calendar.weekdaySymbols + calendar.monthSymbols).map { $0.lowercased() })
    }()

    /// Whether two phrases are the same apart from their digits, e.g. "v1" and "v2".
    private static func differOnlyInDigits(_ a: String, _ b: String) -> Bool {
        let letters = { (text: String) in text.lowercased().filter { !$0.isNumber } }
        return letters(a) == letters(b)
    }

    private static func words(_ text: String) -> [String] { WordDiff.words(in: text).map(String.init) }

    private static func trimmed(_ text: String) -> String? {
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        return result.isEmpty ? nil : result
    }

    /// Where `pasted` sits in `text`, last match first. Its outer words may be attached to text
    /// that was already there, like an opening bracket.
    static func locate(_ pasted: [String], in text: [String]) -> Range<Int>? {
        guard let first = pasted.first, let last = pasted.last, pasted.count <= text.count else { return nil }
        for start in stride(from: text.count - pasted.count, through: 0, by: -1) {
            let end = start + pasted.count
            let matches = pasted.count == 1
                ? text[start].contains(first)
                : text[start].hasSuffix(first) && text[end - 1].hasPrefix(last)
                    && text[(start + 1)..<(end - 1)].elementsEqual(pasted[1..<(pasted.count - 1)])
            if matches { return start..<end }
        }
        return nil
    }

    /// The runs of words that differ, as matching ranges in both texts.
    private static func hunks(from old: [String], to new: [String]) -> [(old: Range<Int>, new: Range<Int>)] {
        let prefix = zip(old, new).prefix { $0 == $1 }.count
        let suffix = zip(old.dropFirst(prefix).reversed(), new.dropFirst(prefix).reversed()).prefix { $0 == $1 }.count
        let oldMiddle = old[prefix..<(old.count - suffix)], newMiddle = new[prefix..<(new.count - suffix)]
        guard max(oldMiddle.count, newMiddle.count) <= maxEditedWords else { return [] }
        let alignment = WordAlignment(oldMiddle.joined(separator: " "), newMiddle.joined(separator: " "), mode: .exact)

        var hunks: [(old: Range<Int>, new: Range<Int>)] = []
        var i = 0, j = 0
        while i < oldMiddle.count || j < newMiddle.count {
            let oldStart = i, newStart = j
            while i < oldMiddle.count, alignment.first[i].isChanged { i += 1 }
            while j < newMiddle.count, alignment.second[j].isChanged { j += 1 }
            if i > oldStart || j > newStart {
                hunks.append((prefix + oldStart..<prefix + i, prefix + newStart..<prefix + j))
            }
            // Both now sit on the same unchanged word, or at the end.
            i += 1
            j += 1
        }
        return hunks
    }

    /// What the speech model wrote for the words at `range` of `pasted`: `original` itself if it's
    /// in the transcript, else the transcript's words between the same neighbours.
    private static func transcribed(_ original: String?, at range: Range<Int>, of pasted: String, raw: String) -> String? {
        let key = { (text: String) in words(text).compactMap { trimmed($0)?.lowercased() } }
        let rawKeys = key(raw)
        if let original {
            let phrase = key(original)
            if !phrase.isEmpty, rawKeys.indices.contains(where: { rawKeys[$0...].starts(with: phrase) }) { return original }
        }
        let alignment = WordAlignment(pasted, raw, mode: .wordsOnly)
        // Unchanged words pair up in order, so counting them finds the neighbours in the transcript.
        let matchesBefore = alignment.first[..<range.lowerBound].filter { !$0.isChanged && trimmed($0.text) != nil }.count
        let matchesAfter = alignment.first[range.upperBound...].filter { !$0.isChanged && trimmed($0.text) != nil }.count
        let matched = alignment.second.indices.filter { !alignment.second[$0].isChanged && trimmed(alignment.second[$0].text) != nil }
        let start = matchesBefore == 0 ? 0 : matched[matchesBefore - 1] + 1
        let end = matchesAfter == 0 ? alignment.second.count : matched[matched.count - matchesAfter]
        guard start < end, end - start <= maxHeardWords else { return nil }
        return PronunciationProbe.normalize(alignment.second[start..<end].map(\.text).joined(separator: " "))
    }

    // MARK: Similarity

    /// How alike two phrases sound, from 0 to 1: letters in common once spacing, case and
    /// spellings of the same sound are set aside.
    static func similarity(_ a: String, _ b: String) -> Double {
        let a = soundKey(a), b = soundKey(b)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var previous = Array(0...b.count)
        for i in a.indices {
            var current = [i + 1]
            for j in b.indices {
                current.append(min(previous[j] + (a[i] == b[j] ? 0 : 1), previous[j + 1] + 1, current[j] + 1))
            }
            previous = current
        }
        return 1 - Double(previous[b.count]) / Double(max(a.count, b.count))
    }

    private static func soundKey(_ text: String) -> [Character] {
        var key = text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .filter { $0.isLetter || $0.isNumber }
        for (spelling, sound) in [("ph", "f"), ("ck", "k"), ("c", "k"), ("q", "k"), ("z", "s"), ("y", "i")] {
            key = key.replacingOccurrences(of: spelling, with: sound)
        }
        return key.reduce(into: []) { if $0.last != $1 { $0.append($1) } }
    }
}

/// Follows a text box after a paste and reports corrections to the pasted text once the user
/// pauses, or straight away when the box is cleared (the message was sent) or `finish()` is called.
/// Fed with the box's text as it's read.
public struct CorrectionTracker {
    /// How long the text must stay the same before an edit counts as done.
    static let settleTime: TimeInterval = 2

    private let pasted: String
    private let raw: String
    private let isOrdinary: (String) -> Bool
    private var before: String?
    private var latest = ""
    private var changedAt = Date.distantPast
    private var checked = true
    private var reported: [PasteCorrection] = []
    public private(set) var isFinished = false

    /// Whether the pasted text has shown up in the box yet.
    public var hasFoundPaste: Bool { before != nil }

    public init(pasted: String, raw: String, isOrdinary: @escaping (String) -> Bool) {
        self.pasted = pasted
        self.raw = raw
        self.isOrdinary = isOrdinary
    }

    /// How long to follow the box: twice as long as the user spoke, and at least 30 seconds.
    public static func watchDuration(audioSeconds: TimeInterval) -> TimeInterval {
        max(30, audioSeconds * 2)
    }

    /// Takes the box's current text. Returns the corrections when they differ from those last
    /// returned (empty if the user undid them), else nil.
    public mutating func observe(_ text: String, at date: Date) -> [PasteCorrection]? {
        guard !isFinished else { return nil }
        guard before != nil else {
            if PasteCorrection.locate(WordDiff.words(in: pasted).map(String.init),
                                      in: WordDiff.words(in: text).map(String.init)) != nil {
                before = text
                latest = text
            }
            return nil
        }
        if text.allSatisfy(\.isWhitespace) { return finish() }
        if text != latest {
            latest = text
            changedAt = date
            checked = false
            return nil
        }
        guard !checked, date.timeIntervalSince(changedAt) >= Self.settleTime else { return nil }
        return check()
    }

    /// Stops following, reporting an edit that hadn't settled yet.
    public mutating func finish() -> [PasteCorrection]? {
        guard !isFinished else { return nil }
        isFinished = true
        return checked ? nil : check()
    }

    private mutating func check() -> [PasteCorrection]? {
        checked = true
        guard let before else { return nil }
        let found = PasteCorrection.find(pasted: pasted, raw: raw, before: before, after: latest, isOrdinary: isOrdinary)
        guard found != reported else { return nil }
        reported = found
        return found
    }
}
