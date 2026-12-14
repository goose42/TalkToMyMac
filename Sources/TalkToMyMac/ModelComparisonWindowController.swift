import AppKit
import SwiftUI
import TalkToMyMacCore

/// Owns the Compare Models window and what outlives it: a comparison keeps running, and
/// models keep downloading, while the window is closed.
@available(macOS 26.0, *)
@MainActor
final class ModelComparisonWindowController: NSObject, NSWindowDelegate {
    let store = ComparisonStore()
    let models: DictationModels
    let runner: ComparisonRunner

    private let settings: FormattingSettings
    private let transcriptionStore: TranscriptionStore
    private var window: NSWindow?

    init(speechService: SpeechTranscriptionService, models: DictationModels, settings: FormattingSettings,
         transcriptionStore: TranscriptionStore, isDictating: @escaping @MainActor () -> Bool) {
        self.models = models
        self.settings = settings
        self.transcriptionStore = transcriptionStore
        runner = ComparisonRunner(store: store, speechService: speechService, isDictating: isDictating)
        super.init()
        models.isComparing = { [runner] in runner.progress != nil }
    }

    var isOpen: Bool { window.map { $0.isVisible || $0.isMiniaturized } ?? false }

    func showWindow() {
        DockPresence.windowOpened(self)
        models.library.refresh()
        if window == nil { window = makeWindow() }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func makeWindow() -> NSWindow {
        let controller = NSHostingController(rootView: ModelComparisonView(
            store: store, models: models, runner: runner, settings: settings, transcriptionStore: transcriptionStore))
        controller.sizingOptions = []
        let window = NSWindow(contentViewController: controller)
        window.title = "Compare Models"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbar = NSToolbar()
        window.toolbarStyle = .unified
        window.setContentSize(NSSize(width: 1_120, height: 760))
        window.contentMinSize = NSSize(width: 860, height: 520)
        window.center()
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }

    func windowWillClose(_ notification: Notification) {
        // Dropping the content stops any playback.
        window = nil
        DockPresence.windowClosed(self)
    }
}
