import Foundation
import NaturalLanguage

/// Fits a dictation into the text around the cursor. Speech models write every dictation as a full
/// sentence, so one that lands inside a sentence loses its capital and period, and gets any
/// space it needs to not run into its neighbours.
public enum SentenceFit {
    private static let enders: Set<Character> = [".", "!", "?", "…", "。", "！", "？"]
    private static let closers: Set<Character> = ["\"", "'", "”", "’", ")", "]", "}", "»"]
    private static let openers: Set<Character> = ["(", "[", "{", "“", "‘", "«"]
    /// Punctuation that's followed by a space, apart from straight quotes, which can open or close.
    private static let spacedPunctuation: Set<Character> = [".", "!", "?", "…", ",", ";", ":", "”", "’", ")", "]", "}", "»", "%"]
    private static let abbreviations: Set<String> = ["e.g.", "i.e.", "vs.", "cf.", "mr.", "mrs.", "ms.", "dr."]

    /// `isOrdinary` says whether a word, given as dictated, is also a word in lowercase. Many names
    /// aren't; the ones that pass, like "sam", are looked for separately.
    /// `language` is the dictation's ISO code, or nil to detect it.
    public static func apply(_ text: String, in context: CursorContext, dictionary: [DictionaryEntry],
                             language: String?, isOrdinary: (String) -> Bool) -> String {
        // Several lines are a layout of their own, like a dictated email.
        guard !text.isEmpty, !text.contains(where: \.isNewline) else { return text }
        let lineBefore = context.before.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).last ?? ""
        let lineAfter = context.after.prefix { !$0.isNewline }

        var result = text
        if isUnfinished(lineBefore) {
            if !lineAfter.allSatisfy(\.isWhitespace) { result = ShortDictation.droppingPeriod(result) }
            // Other languages may capitalize mid-sentence, as German does its nouns. The text box helps
            // detection, which is unreliable on a few words.
            if DeterministicCleanup.runs(on: context.before + " " + text, language: language),
               !startsWithTerm(result, dictionary), isOrdinary(firstWord(of: result)),
               !isName(String(result.prefix { $0.isLetter })) {
                result = ShortDictation.lowercasingStart(result)
            }
        }

        let opensQuote = lineBefore.count { $0 == "\"" } % 2 == 1
        if let previous = lineBefore.last, let first = result.first,
           isWord(previous) || spacedPunctuation.contains(previous) || (previous == "\"" && !opensQuote),
           isWord(first) || openers.contains(first) || first == "\"",
           !isUnspaced(previous), !isUnspaced(first) {
            result = " " + result
        }
        if let last = result.last, let next = lineAfter.first,
           isWord(last) || spacedPunctuation.contains(last),
           isWord(next) || openers.contains(next) || (next == "\"" && !opensQuote),
           !isUnspaced(last), !isUnspaced(next) {
            result += " "
        }
        return result
    }

    /// Whether `line`, the text between the start of the line and the cursor, stops partway
    /// through a sentence. A bullet or other marker alone is still the start of one.
    private static func isUnfinished(_ line: Substring) -> Bool {
        guard line.contains(where: isWord) else { return false }
        var rest = line
        while let last = rest.last, last.isWhitespace || closers.contains(last) { rest.removeLast() }
        guard let last = rest.last, enders.contains(last) else { return true }
        let word = rest.split(whereSeparator: \.isWhitespace).last?.drop { !isWord($0) } ?? ""
        return abbreviations.contains(word.lowercased())
    }

    private static func firstWord(of text: String) -> String {
        String(text.prefix { $0.isLetter || $0 == "'" || $0 == "’" })
    }

    /// Whether `word` is usually a name. It's judged in a fixed sentence, because in the user's own
    /// the capital alone can make a word like "Quick" look like one. Names that are also common
    /// words, like "Will" and "Mark", don't count.
    private static func isName(_ word: String) -> Bool {
        let lead = "I met "
        let sentence = lead + word + " yesterday."
        let tagger = NLTagger(tagSchemes: [.nameType])
        tagger.string = sentence
        tagger.setLanguage(.english, range: sentence.startIndex..<sentence.endIndex)
        let start = sentence.index(sentence.startIndex, offsetBy: lead.count)
        let tag = tagger.tag(at: start, unit: .word, scheme: .nameType).0
        return tag == .personalName || tag == .placeName || tag == .organizationName
    }

    private static func startsWithTerm(_ text: String, _ dictionary: [DictionaryEntry]) -> Bool {
        dictionary.contains { entry in
            !entry.written.isEmpty && text.hasPrefix(entry.written)
                && !(text.dropFirst(entry.written.count).first.map(isWord) ?? false)
        }
    }

    private static func isWord(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    /// Whether `character` belongs to a script written without spaces between words: Thai, Lao,
    /// Burmese, Khmer, Chinese or Japanese.
    private static func isUnspaced(_ character: Character) -> Bool {
        guard let scalar = character.unicodeScalars.first?.value else { return false }
        return [0x0E00...0x0EFF, 0x1000...0x109F, 0x1780...0x17FF, 0x3000...0x30FF, 0x3400...0x9FFF,
                0xF900...0xFAFF, 0xFF00...0xFFEF, 0x20000...0x3FFFF].contains { $0.contains(scalar) }
    }
}
