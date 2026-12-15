import AppKit

enum SpellCheck {
    /// Whether the spell checker knows the lowercased word. It accepts most capitalized and
    /// mixed-case words, names or not, so those are judged by their lowercase form. Only the user's
    /// main language counts: left to itself it tries them all, and "otel" is Turkish for hotel.
    static func isOrdinary(_ word: String) -> Bool {
        MainActor.assumeIsolated {
            let checker = NSSpellChecker.shared
            return checker.checkSpelling(of: word.lowercased(), startingAt: 0, language: checker.language(),
                                         wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).length == 0
        }
    }
}
