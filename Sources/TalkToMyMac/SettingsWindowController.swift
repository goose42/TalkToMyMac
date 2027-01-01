import AppKit
import AVFoundation
import SwiftUI
import TalkToMyMacCore

/// Manages the settings window. Call `showWindow()` to open or bring to front.
///
/// While the window is open the app switches to the `.regular` activation policy, so it gets a
/// Dock icon and a Cmd-Tab entry. As a menu-bar-only (`.accessory`) app, clicking another app
/// buries the window with no way back to it. Closing the last window restores `.accessory`.
@available(macOS 26.0, *)
@MainActor
final class SettingsWindowController: NSObject, NSWindowDelegate {
    private var window: NSWindow?
    private let speechService: SpeechTranscriptionService
    private let dictationModels: DictationModels
    private let transcriptionRouter: TranscriptionRouter
    private let formatter: FoundationModelFormatter
    private let groqFormatter: GroqFormatter
    private let openRouterFormatter: OpenRouterFormatter
    private let settings: FormattingSettings
    private let shortcuts: ShortcutManager
    private let transcriptionStore: TranscriptionStore
    private let floatingIndicator: FloatingIndicatorController
    private let dictionaryEditor: DictionaryEditor
    private let comparison: ModelComparisonWindowController
    private let updater: AppUpdater?

    init(speechService: SpeechTranscriptionService, dictationModels: DictationModels,
         transcriptionRouter: TranscriptionRouter,
         formatter: FoundationModelFormatter,
         groqFormatter: GroqFormatter, openRouterFormatter: OpenRouterFormatter,
         settings: FormattingSettings, shortcuts: ShortcutManager, transcriptionStore: TranscriptionStore,
         floatingIndicator: FloatingIndicatorController, updater: AppUpdater?) {
        self.updater = updater
        self.speechService = speechService
        self.dictationModels = dictationModels
        self.transcriptionRouter = transcriptionRouter
        self.formatter = formatter
        self.groqFormatter = groqFormatter
        self.openRouterFormatter = openRouterFormatter
        self.settings = settings
        self.shortcuts = shortcuts
        self.transcriptionStore = transcriptionStore
        self.floatingIndicator = floatingIndicator
        self.comparison = ModelComparisonWindowController(
            speechService: speechService, models: dictationModels, settings: settings,
            transcriptionStore: transcriptionStore, isDictating: { floatingIndicator.model.phase != .idle })
        self.dictionaryEditor = DictionaryEditor(
            entries: settings.dictionaryEntries,
            generator: FoundationModelEntryGenerator()
        ) { [settings] entries in
            settings.dictionaryEntries = entries
        }
    }

    /// Adds a correction the user made after a paste to the dictionary.
    func learn(_ correction: PasteCorrection) {
        // The file may have been edited elsewhere, e.g. on another Mac via iCloud.
        if let entries = settings.reloadDictionaryFile() { dictionaryEditor.replaceAll(entries) }
        dictionaryEditor.learn(written: correction.written, heard: correction.heard)
    }

    /// Brings back whichever window the Dock icon stands for; Settings if both are open.
    func reopen() {
        if window?.isVisible != true, window?.isMiniaturized != true, comparison.isOpen {
            comparison.showWindow()
        } else {
            showWindow()
        }
    }

    func showWindow() {
        DockPresence.windowOpened(self)

        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let root = SettingsRootView(
            speechService: speechService, dictationModels: dictationModels,
            transcriptionRouter: transcriptionRouter, formatter: formatter,
            groqFormatter: groqFormatter, openRouterFormatter: openRouterFormatter,
            settings: settings, shortcuts: shortcuts,
            transcriptionStore: transcriptionStore, floatingIndicator: floatingIndicator,
            dictionaryEditor: dictionaryEditor, comparison: comparison, updater: updater
        )
        let controller = NSHostingController(rootView: root)
        controller.sizingOptions = []

        let win = NSWindow(contentViewController: controller)
        win.title = "Settings"
        // Full-size content plus an (empty) unified toolbar lets the sidebar run up under the
        // title bar, as in System Settings.
        win.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        win.toolbar = NSToolbar()
        win.toolbarStyle = .unified
        win.setContentSize(Self.contentSize)
        win.contentMinSize = Self.contentMinSize
        win.center()
        win.isReleasedWhenClosed = false
        win.delegate = self
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)

        self.window = win
    }

    func windowWillClose(_ notification: Notification) {
        DockPresence.windowClosed(self)
    }

    private static let contentSize = NSSize(width: 980, height: 760)
    private static let contentMinSize = NSSize(width: 720, height: 480)
}

// MARK: - Sidebar

@available(macOS 26.0, *)
private struct SettingsRootView: View {
    let speechService: SpeechTranscriptionService
    let dictationModels: DictationModels
    let transcriptionRouter: TranscriptionRouter
    let formatter: FoundationModelFormatter
    let groqFormatter: GroqFormatter
    let openRouterFormatter: OpenRouterFormatter
    let settings: FormattingSettings
    let shortcuts: ShortcutManager
    let transcriptionStore: TranscriptionStore
    let floatingIndicator: FloatingIndicatorController
    let dictionaryEditor: DictionaryEditor
    let comparison: ModelComparisonWindowController
    let updater: AppUpdater?

    @State private var selection: SettingsPane? = .general

    var body: some View {
        NavigationSplitView {
            // `id: \.self` tags each row with the pane itself, matching `selection`'s type.
            // Tagged by `SettingsPane.ID` (a String) instead, clicks never change the selection.
            List(SettingsPane.allCases, id: \.self, selection: $selection) { pane in
                Label(pane.title, systemImage: pane.symbol)
            }
            .navigationSplitViewColumnWidth(min: 180, ideal: 200)
        } detail: {
            let pane = selection ?? .general
            detail(for: pane)
                .navigationTitle(pane.title)
        }
    }

    @ViewBuilder
    private func detail(for pane: SettingsPane) -> some View {
        switch pane {
        case .general:
            SettingsView(speechService: speechService, settings: settings,
                         shortcuts: shortcuts, floatingIndicator: floatingIndicator, updater: updater)
        case .audio:
            AudioSettingsView(settings: settings)
        case .dictionary:
            DictionaryView(editor: dictionaryEditor, settings: settings, transcriber: transcriptionRouter)
        case .formatting:
            FormattingView(formatter: formatter, settings: settings)
        case .commands:
            CommandSettingsView(shortcuts: shortcuts)
        case .models:
            ModelsView(groqFormatter: groqFormatter, openRouterFormatter: openRouterFormatter,
                       models: dictationModels, settings: settings,
                       onCompare: comparison.showWindow)
        case .transcriptions:
            TranscriptionsView(store: transcriptionStore)
        case .instrumentation:
            InstrumentationView(store: transcriptionStore, settings: settings)
        case .storage:
            StorageView(store: transcriptionStore, comparisons: comparison)
        }
    }
}

// MARK: - SwiftUI Settings View

@available(macOS 26.0, *)
private struct SettingsView: View {
    let speechService: SpeechTranscriptionService
    @Bindable var settings: FormattingSettings
    let shortcuts: ShortcutManager
    let floatingIndicator: FloatingIndicatorController
    let updater: AppUpdater?

    // Both are granted out-of-process in System Settings with no notification to observe,
    // so they're polled while this tab is on screen.
    @State private var micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
    @State private var accessibilityTrusted = PasteDelivery.isAccessibilityTrusted
    /// Mirrors `floatingIndicator.isVisible`, which isn't observable; Settings is the only
    /// place it changes.
    @State private var showFloatingIndicator: Bool

    init(speechService: SpeechTranscriptionService, settings: FormattingSettings,
         shortcuts: ShortcutManager, floatingIndicator: FloatingIndicatorController, updater: AppUpdater?) {
        self.updater = updater
        self.speechService = speechService
        self.settings = settings
        self.shortcuts = shortcuts
        self.floatingIndicator = floatingIndicator
        _showFloatingIndicator = State(initialValue: floatingIndicator.isVisible)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("Push to talk (hold)") {
                    ShortcutRecorderView(
                        shortcut: shortcuts.holdShortcut,
                        registrationError: shortcuts.holdError,
                        onListeningChanged: setListening,
                        onCapture: { shortcuts.update(.hold, to: $0) }
                    )
                }
                LabeledContent("Start / stop (toggle)") {
                    ShortcutRecorderView(
                        shortcut: shortcuts.toggleShortcut,
                        registrationError: shortcuts.toggleError,
                        onListeningChanged: setListening,
                        onCapture: { shortcuts.update(.toggle, to: $0) }
                    )
                }
                LabeledContent("Start / stop (mouse button)") {
                    MouseButtonRecorderView(
                        shortcut: shortcuts.toggleMouseButton,
                        registrationError: shortcuts.mouseButtonError,
                        onListeningChanged: setListening,
                        onChange: { shortcuts.updateMouseButton(to: $0) }
                    )
                }
            } header: {
                Text("Shortcuts")
            } footer: {
                Text("Hold the push-to-talk shortcut while speaking and release to transcribe. "
                     + "Or press the toggle shortcut once to start and again to stop — pressing it "
                     + "while holding push-to-talk keeps the recording going hands-free. "
                     + "Press Esc during either to discard the recording.\n\n"
                     + "A middle or side mouse button can do the same as the toggle shortcut. To set one, "
                     + "click the field and press the button with the pointer over this window. "
                     + "The button then stops doing its usual job, such as Back, in other apps.\n\n"
                     + "macOS can't detect clashes with other apps' shortcuts — if one doesn't "
                     + "respond, another app or a system shortcut (e.g. Spotlight, input "
                     + "source switching) probably has it; pick a different combination.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Show floating recording indicator", isOn: $showFloatingIndicator)
                    .onChange(of: showFloatingIndicator) { _, visible in
                        floatingIndicator.isVisible = visible
                    }
                Toggle("Preview dictated text", isOn: $settings.dictationPreview)
                    .disabled(!showFloatingIndicator)
                if settings.dictationPreview {
                    Picker("Preview content", selection: $settings.dictationPreviewMode) {
                        Text("Latest sentence (fixed size)").tag(DictationPreviewMode.latestSentence)
                        Text("Entire dictation (expands)").tag(DictationPreviewMode.entireDictation)
                    }
                    .disabled(!showFloatingIndicator)
                }
            } header: {
                Text("Recording Indicator")
            } footer: {
                Text("A small dot that stays above all windows and expands into a live waveform "
                     + "while recording. Drag it to move it anywhere on screen. "
                     + "Previews use your dictation model to show "
                     + "early results and update about every two seconds. The final text may differ.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Permissions") {
                microphoneStatusView
                accessibilityStatusView
            }

            Section {
                speechStatusView
            } header: {
                Text("Apple Speech Model")
            } footer: {
                Text("Apple's on-device speech model for your Mac's language transcribes dictations "
                     + "unless another model is selected and loaded on the Models tab. macOS downloads it "
                     + "once, the first time the app runs; after that it works offline.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Paste at cursor after dictation", isOn: $settings.autoPasteEnabled)
                Toggle("Match the sentence around the cursor", isOn: $settings.fitToSentence)
                    .disabled(!settings.autoPasteEnabled)
                Toggle("Suggest dictionary words from my edits", isOn: $settings.learnFromEdits)
                    .disabled(!settings.autoPasteEnabled)
            } header: {
                Text("Delivery")
            } footer: {
                Text("Dictating into the middle of a sentence leaves out the capital letter and period, and adds "
                     + "missing spaces. The text around the cursor is read just before pasting.\n\n"
                     + "If you fix a mis-heard word right after dictating it, the recording indicator offers to "
                     + "add it to your dictionary. The text box you dictated into is read for up to twice as "
                     + "long as you spoke (at least 30 seconds).\n\n"
                     + "For both, the text stays on this Mac and isn’t saved. They don’t work in some "
                     + "apps, including Chrome, Zed and terminals.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Software Update") {
                LabeledContent("Version", value: Self.version)
                if let updater {
                    @Bindable var updater = updater
                    Toggle("Check for updates automatically", isOn: $updater.checksAutomatically)
                    LabeledContent(updater.availableVersion.map { "Version \($0) is available" } ?? "Updates") {
                        Button(updater.availableVersion == nil ? "Check Now" : "Update…") { updater.checkForUpdates() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .task {
            await speechService.prepare()
        }
        .task {
            while !Task.isCancelled {
                micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
                accessibilityTrusted = PasteDelivery.isAccessibilityTrusted
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "–"

    private func setListening(_ listening: Bool) {
        listening ? shortcuts.suspend() : shortcuts.resume()
    }

    // MARK: Speech status

    @ViewBuilder
    private var speechStatusView: some View {
        if speechService.isReady {
            Label("Ready (\(speechService.resolvedLocale.identifier))", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.callout)
        } else if speechService.isDownloading {
            Label("Downloading model…", systemImage: "arrow.down.circle")
                .foregroundStyle(.orange)
                .font(.callout)
        } else if let err = speechService.loadError {
            VStack(alignment: .leading, spacing: 8) {
                Label(err, systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.callout)
                Button("Download Model") {
                    Task { await speechService.downloadModelIfNeeded() }
                }
            }
        } else {
            Label("Checking availability…", systemImage: "ellipsis.circle")
                .foregroundStyle(.secondary)
                .font(.callout)
        }
    }

    // MARK: Microphone status

    @ViewBuilder
    private var microphoneStatusView: some View {
        switch micStatus {
        case .authorized:
            Label("Microphone access granted", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        case .notDetermined:
            VStack(alignment: .leading, spacing: 8) {
                Label("Microphone access not yet requested", systemImage: "questionmark.circle.fill")
                    .foregroundStyle(.orange)
                    .font(.caption)
                Button("Request Access") {
                    AVCaptureDevice.requestAccess(for: .audio) { _ in }
                }
            }
        default:
            VStack(alignment: .leading, spacing: 8) {
                Label("Microphone access denied — required to record", systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                Button("Open System Settings…") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                        NSWorkspace.shared.open(url)
                    }
                }
            }
        }
    }

    // MARK: Accessibility status

    @ViewBuilder
    private var accessibilityStatusView: some View {
        if accessibilityTrusted {
            Label("Permission to paste into other apps granted", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green)
                .font(.caption)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Label("Permission required for auto-paste", systemImage: "xmark.circle.fill")
                    .foregroundStyle(.red)
                    .font(.caption)
                Button("Grant Access…") {
                    PasteDelivery.requestAccessibilityPermission()
                    PasteDelivery.openAccessibilitySettings()
                }
                Text(ControlPermission.current.instructions)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
