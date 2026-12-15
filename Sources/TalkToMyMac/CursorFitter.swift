import AppKit
import TalkToMyMacCore

/// Reads the text around the cursor just before a paste and fits the dictation to it (see
/// `SentenceFit`). Leaves the text alone when it won't be pasted, in terminals, whose text is
/// the whole scrollback, and when the text box can't be read quickly.
/// `@unchecked Sendable`: holds only an immutable reference to a thread-agnostic object.
final class CursorFitter: CursorFitting, @unchecked Sendable {
    private let settings: FormattingSettings
    /// The paste waits for this, so an app that's slow to answer is given up on.
    private static let timeout: Duration = .milliseconds(300)

    init(settings: FormattingSettings) {
        self.settings = settings
    }

    func fit(_ text: String) async -> String {
        guard settings.fitToSentence, settings.autoPasteEnabled, PasteDelivery.isAccessibilityTrusted,
              let pid = await Self.targetApp(),
              let context = await withDeadline(Self.timeout, operation: { await TextBoxReader.cursorContext(pid: pid) }) ?? nil
        else { return text }
        return await MainActor.run { [settings] in
            SentenceFit.apply(text, in: context, dictionary: settings.dictionaryEntries,
                              language: settings.transcriptionLanguage, isOrdinary: SpellCheck.isOrdinary)
        }
    }

    @MainActor
    private static func targetApp() -> pid_t? {
        guard !TerminalApps.isFrontmost, let app = NSWorkspace.shared.frontmostApplication,
              app.bundleIdentifier != Bundle.main.bundleIdentifier else { return nil }
        return app.processIdentifier
    }
}
