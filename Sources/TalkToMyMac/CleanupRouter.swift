import TalkToMyMacCore

/// The cleaner the recording pipeline sees. The dictionary's written forms are always swapped
/// in here (the formatting model never sees the dictionary); full deterministic cleanup runs
/// too when it's on and the dictation is in English. The settings are read on every call, so
/// toggling cleanup, editing the dictionary or changing the language takes effect on the
/// next dictation.
/// `@unchecked Sendable`: holds only an immutable reference to a thread-agnostic object.
final class CleanupRouter: TextCleaning, @unchecked Sendable {
    private let settings: FormattingSettings

    init(settings: FormattingSettings) {
        self.settings = settings
    }

    func clean(_ text: String) -> String? {
        DeterministicCleanup.clean(text, dictionary: settings.dictionaryEntries,
                                   fullCleanup: settings.deterministicCleanupEnabled, language: language)
    }

    /// The language the selected model is told to expect, if any.
    private var language: String? { settings.transcriptionLanguage }
}
