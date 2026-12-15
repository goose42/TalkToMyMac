/// Dictations this short read as fragments ("sounds good"), not sentences, so they lose the
/// trailing period and the sentence-start capital.
public enum ShortDictation {
    public static let maxWords = 2

    /// Drops one trailing period (not an ellipsis) and lowercases the first letter when the
    /// first word is plainly capitalized — "I", "OK" and "iPhone" keep their case.
    public static func apply(_ text: String) -> String {
        guard WordDiff.wordCount(text) <= maxWords else { return text }
        return lowercasingStart(droppingPeriod(text))
    }

    /// Drops one trailing period, but not an ellipsis.
    static func droppingPeriod(_ text: String) -> String {
        text.hasSuffix(".") && !text.hasSuffix("..") ? String(text.dropLast()) : text
    }

    /// Lowercases the first letter when the first word is plainly capitalized.
    static func lowercasingStart(_ text: String) -> String {
        let firstWord = text.prefix { $0.isLetter }
        guard let first = firstWord.first, first.isUppercase, firstWord.count > 1,
              firstWord.dropFirst().allSatisfy(\.isLowercase) else { return text }
        return first.lowercased() + text.dropFirst()
    }
}
