import AppKit
import TalkToMyMacCore

/// Follows the text box a dictation was pasted into, through the Accessibility API, and reports
/// words the user fixes there. Follows it for `CorrectionTracker.watchDuration`, or until the box is
/// cleared, focus moves elsewhere, the app is no longer frontmost, or `stop()` is called. Password
/// fields are never read, and the text is only held in memory while it's being followed.
@MainActor
final class PasteEditWatcher {
    /// Called when the corrections change; empty when the user undid them.
    var onCorrections: (([PasteCorrection]) -> Void)?
    private var task: Task<Void, Never>?

    private static let pollInterval: Duration = .milliseconds(400)
    /// How long to wait for the paste to show up in a readable text box.
    private static let pasteTimeout: TimeInterval = 5

    func start(pasted: String, raw: String, audioSeconds: TimeInterval, pid: pid_t) {
        stop()
        let duration = CorrectionTracker.watchDuration(audioSeconds: audioSeconds)
        task = Task { [weak self] in
            let reader = TextBoxReader(pid: pid)
            var tracker = CorrectionTracker(pasted: pasted, raw: raw, isOrdinary: SpellCheck.isOrdinary)
            let began = Date()
            watching: while !Task.isCancelled, Date().timeIntervalSince(began) < duration,
                            NSWorkspace.shared.frontmostApplication?.processIdentifier == pid {
                let reading = await reader.read(followingFocus: !tracker.hasFoundPaste)
                guard !Task.isCancelled else { return }
                switch reading {
                case .text(let text):
                    if let corrections = tracker.observe(text, at: Date()) { self?.onCorrections?(corrections) }
                    if tracker.isFinished { return }
                case .unavailable: break
                case .ended:       break watching
                }
                if !tracker.hasFoundPaste, Date().timeIntervalSince(began) > Self.pasteTimeout { return }
                try? await Task.sleep(for: Self.pollInterval)
            }
            guard !Task.isCancelled, let corrections = tracker.finish() else { return }
            self?.onCorrections?(corrections)
        }
    }

    /// Stops following without reporting anything more.
    func stop() {
        task?.cancel()
        task = nil
    }

    /// Asks an Electron app to expose its text, which takes it a couple of seconds, so it's ready
    /// by the time the dictation is pasted. It stays on until that app quits.
    func prepareFrontmostApp() {
        guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleURL,
              FileManager.default.fileExists(atPath: bundle.appendingPathComponent(
                  "Contents/Frameworks/Electron Framework.framework").path) else { return }
        TextBoxReader.exposeElectronText(pid: app.processIdentifier)
    }
}
