import AppKit
import AVFoundation
import FoundationModels
import OSLog
import TalkToMyMacCore

// MARK: - AppDelegate

@available(macOS 26.0, *)
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation, RecordingIndicator, PermissionChecking {

    // -- UI --
    private var statusItem: NSStatusItem!
    private var menu: NSMenu!
    private var toggleMenuItem: NSMenuItem!
    private var copyLastMenuItem: NSMenuItem!
    /// Nil in builds made from source, which don't update themselves.
    private var updater: AppUpdater?
    /// Polls for Accessibility being granted, since that happens out-of-process in
    /// System Settings and there's no notification for it.
    private var accessibilityWatchTimer: Timer?
    private var hasShownAccessibilityAlert = false
    private let logger = Logger(subsystem: "com.talktomymac.dictate", category: "AppDelegate")

    // -- Core --
    private var controller: RecorderController!
    /// Runs CoreAudio work (opening the mic, muting output) off the main thread; see `AudioCapture`.
    private let audioQueue = AudioWorkQueue(label: "com.talktomymac.audio")
    private lazy var audioCapture = AudioCapture(queue: audioQueue)
    private let speechService = SpeechTranscriptionService()
    private let parakeetService = ParakeetTranscriptionService()
    private let helperService = HelperTranscriptionService()
    private let formattingSettings = FormattingSettings()
    private lazy var transcriptionRouter = TranscriptionRouter(
        settings: formattingSettings, apple: speechService, parakeet: parakeetService, hosted: helperService)
    private lazy var dictationModels = DictationModels(
        library: ComparisonModelLibrary(), settings: formattingSettings, parakeet: parakeetService, hosted: helperService)
    private var formatter: FoundationModelFormatter!
    private var groqFormatter: GroqFormatter!
    private var openRouterFormatter: OpenRouterFormatter!
    private var pasteDelivery: PasteDelivery!
    private let editWatcher = PasteEditWatcher()
    private let shortcuts = ShortcutManager()
    private var settingsController: SettingsWindowController!
    private let transcriptionStore = TranscriptionStore()
    private var floatingIndicator: FloatingIndicatorController!
    private var systemAudioMuter: SystemAudioMuter!

    // MARK: NSApplicationDelegate

    // Prevent App Nap from suspending this background-only app.
    private var activityToken: NSObjectProtocol?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Keep the app alive — LSUIElement apps are aggressively napped/terminated.
        activityToken = ProcessInfo.processInfo.beginActivity(
            options: .userInitiatedAllowingIdleSystemSleep,
            reason: "Status bar dictation app must remain responsive"
        )

        formatter = FoundationModelFormatter(settings: formattingSettings)
        groqFormatter = GroqFormatter(settings: formattingSettings)
        openRouterFormatter = OpenRouterFormatter(settings: formattingSettings)
        pasteDelivery = PasteDelivery(settings: formattingSettings)

        // Always-on-top dot that becomes a live waveform while recording.
        floatingIndicator = FloatingIndicatorController()
        floatingIndicator.rewritePaste = { [weak self] old, new in
            self?.pasteDelivery.replaceLastPaste(old, with: new) ?? false
        }
        editWatcher.onCorrections = { [weak self] in self?.offerCorrections($0) }
        floatingIndicator.answerSuggestion = { [weak self] correction, add in
            if add {
                self?.settingsController.learn(correction)
            } else {
                self?.formattingSettings.ignoredCorrections.insert(correction.key)
            }
        }
        floatingIndicator.copyLastTranscript = { [weak self] in self?.copyLastDictation() }
        floatingIndicator.toggleRecording = { [weak self] in self?.toggleRecording() }
        floatingIndicator.hasLastTranscript = { [weak self] in self?.hasLastDictation ?? false }
        let indicatorModel = floatingIndicator.model
        audioCapture.inputDevice = { [formattingSettings] in formattingSettings.inputDevice }
        audioCapture.raiseInputVolume = { [formattingSettings] in formattingSettings.raiseInputVolume }
        audioCapture.meterRange = { [formattingSettings] in
            formattingSettings.sensitiveWaveform ? .sensitive : .standard
        }
        audioCapture.onLevels = { levels in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { indicatorModel.push(levels) }
            }
        }

        updater = AppUpdater()
        settingsController = SettingsWindowController(
            speechService: speechService,
            dictationModels: dictationModels,
            transcriptionRouter: transcriptionRouter,
            formatter: formatter,
            groqFormatter: groqFormatter,
            openRouterFormatter: openRouterFormatter,
            settings: formattingSettings,
            shortcuts: shortcuts,
            transcriptionStore: transcriptionStore,
            floatingIndicator: floatingIndicator,
            updater: updater
        )

        systemAudioMuter = SystemAudioMuter(settings: formattingSettings, queue: audioQueue)

        // Build the RecorderController: mic → optional boost for quiet speech → Apple Speech or a downloaded model (all
        // on-device) → optional deterministic cleanup → (terminals: pick replacements) → Foundation Models
        // or a remote provider → fit to the text around the cursor → paste → save the audio as AAC.
        controller = RecorderController(
            recorder: audioCapture,
            permissionChecker: self,
            indicator: self,
            transcriber: transcriptionRouter,
            cleaner: CleanupRouter(settings: formattingSettings),
            reviewer: TerminalReviewer(settings: formattingSettings, indicator: floatingIndicator),
            formatter: FormattingRouter(settings: formattingSettings, onDevice: formatter, groq: groqFormatter,
                                        openRouter: openRouterFormatter, notices: floatingIndicator),
            fitter: CursorFitter(settings: formattingSettings),
            outputSink: pasteDelivery,
            denoiser: AudioLeveler(isEnabled: { [formattingSettings] in formattingSettings.boostQuietSpeech }),
            systemAudio: systemAudioMuter,
            archiver: RecordingArchiver()
        )

        // Status bar item
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            if let img = NSImage(systemSymbolName: "mic", accessibilityDescription: "TalkToMyMac") {
                button.image = img
            } else {
                // SF Symbol unavailable — use a text fallback so the item is visible.
                button.title = "🎤"
            }
        }

        buildMenu()
        statusItem.menu = menu
        buildMainMenu()

        // Global shortcuts: push-to-talk (hold) and start/stop (toggle).
        shortcuts.onEvent = { [weak self] event in
            self?.handleShortcut(event)
        }
        shortcuts.start()

        // A failed start is reported after `start()` has returned, so unwind the recording here.
        audioCapture.onStartFailure = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.handleShortcut(.cancel) } }
        }
        audioCapture.builtInOnly = { [formattingSettings] in formattingSettings.builtInMicrophoneOnly }
        applyAudioWatching()
        formattingSettings.onBuiltInMicrophoneOnlyChange = { [weak self] in
            MainActor.assumeIsolated { self?.applyAudioWatching() }
        }

        // Surface a skipped paste instead of failing silently — the user has no other way
        // to tell the difference between "permission missing" and "the app is broken".
        // `PasteDelivery.skip` already hops to the main queue before invoking this.
        pasteDelivery.onSkip = { [weak self] reason in
            MainActor.assumeIsolated { self?.handlePasteSkipped(reason) }
        }

        // Speech recognition runs fully on-device and needs no authorization prompt, but the
        // model asset may need to be resolved/downloaded on first launch.
        Task { [weak self] in
            await self?.speechService.prepare()
        }

        // Reload the external speech model if it was in use when the app last quit. Until it
        // finishes loading, dictations go to Apple's model.
        Task { [weak self] in
            await self?.dictationModels.loadSelected()
        }

        requestPermissionsAtLaunch()
    }

    /// Clicking the Dock icon (shown only while a window is open) brings the window back, even
    /// when it's minimized.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        settingsController.reopen()
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        accessibilityWatchTimer?.invalidate()
        // Quitting mid-recording mustn't leave the Mac silent or its microphone turned up.
        systemAudioMuter?.restoreAfterRecordingBlocking()
        audioCapture.restoreInputVolumeBlocking()
    }

    // MARK: Permissions (requested up front, not on first use)

    /// Asks for everything the app needs at launch so the user is never surprised
    /// mid-dictation. The two system prompts are chained rather than fired together —
    /// stacking two modal permission dialogs at once is hostile.
    private func requestPermissionsAtLaunch() {
        // Logged unconditionally so permission state is diagnosable from Console.app
        // without needing to reproduce a failed dictation:
        //   log stream --predicate 'subsystem == "com.talktomymac.dictate"'
        logger.notice("""
            Launch permissions — mic: \(self.micPermissionLabel(), privacy: .public), \
            accessibility: \(PasteDelivery.isAccessibilityTrusted ? "granted" : "NOT granted", privacy: .public), \
            autoPasteEnabled: \(self.formattingSettings.autoPasteEnabled, privacy: .public)
            """)

        if micPermission() == .notDetermined {
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                DispatchQueue.main.async {
                    self?.requestAccessibilityIfNeeded()
                }
            }
        } else {
            requestAccessibilityIfNeeded()
        }
        startAccessibilityWatch()
    }

    /// Prompts for Accessibility only when auto-paste is actually enabled and we don't
    /// already have it — re-prompting when already trusted would nag on every launch.
    private func requestAccessibilityIfNeeded() {
        guard formattingSettings.autoPasteEnabled, !PasteDelivery.isAccessibilityTrusted else { return }
        // Shows the system's "open System Settings" dialog.
        PasteDelivery.requestAccessibilityPermission()
    }

    /// Accessibility is granted out-of-process, with no notification to observe, so poll.
    private func startAccessibilityWatch() {
        accessibilityWatchTimer?.invalidate()
        accessibilityWatchTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if PasteDelivery.isAccessibilityTrusted {
                    // Fn shortcuts use an event tap that can't exist before this point.
                    self.shortcuts.retryFailedRegistrations()
                    self.accessibilityWatchTimer?.invalidate()
                    self.accessibilityWatchTimer = nil
                }
            }
        }
    }

    private func handlePasteSkipped(_ reason: PasteDelivery.SkipReason) {
        // Only the missing-permission case is worth interrupting the user about; the others
        // are either intentional (toggle off) or self-evident.
        guard case .accessibilityNotTrusted = reason else { return }
        // Once per launch — Settings → General carries the status from then on, and an alert
        // on every dictation would be worse than the original silence.
        guard !hasShownAccessibilityAlert else { return }
        hasShownAccessibilityAlert = true
        let alert = NSAlert()
        alert.messageText = "Can't Paste at Cursor"
        alert.informativeText = """
            TalkToMyMac needs permission to paste text into other apps. \
            Your transcript was saved and is available in Settings → Transcriptions.

            \(ControlPermission.current.instructions)
            """
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Later")
        // As an accessory (LSUIElement) app we're never active, so a modal alert can come
        // up behind the frontmost window unless we activate first.
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            PasteDelivery.openAccessibilitySettings()
        }
    }

    // MARK: Menu

    private func buildMenu() {
        menu = NSMenu()

        toggleMenuItem = NSMenuItem(title: "Start Recording", action: #selector(toggleRecording), keyEquivalent: "")
        toggleMenuItem.target = self
        menu.addItem(toggleMenuItem)

        menu.addItem(NSMenuItem.separator())

        copyLastMenuItem = NSMenuItem(title: "Copy Last Dictation", action: #selector(copyLastDictation), keyEquivalent: "")
        copyLastMenuItem.target = self
        menu.addItem(copyLastMenuItem)

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)
        if let item = makeUpdateItem() { menu.addItem(item) }

        menu.addItem(NSMenuItem.separator())

        let quitItem = NSMenuItem(title: "Quit", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menu.addItem(quitItem)
    }

    /// The menu bar shown while Settings is open (the app is `.regular` then). Without it the
    /// menu bar would be empty and text fields wouldn't get Cut/Copy/Paste or Undo shortcuts.
    private func buildMainMenu() {
        let mainMenu = NSMenu()

        let appMenu = NSMenu()
        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        appMenu.addItem(settingsItem)
        if let item = makeUpdateItem() { appMenu.addItem(item) }
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(withTitle: "Quit TalkToMyMac", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        mainMenu.addItem(Self.submenuItem(appMenu))

        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        editMenu.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "Z")
        editMenu.addItem(NSMenuItem.separator())
        editMenu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        mainMenu.addItem(Self.submenuItem(editMenu))

        let windowMenu = NSMenu(title: "Window")
        windowMenu.addItem(withTitle: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
        windowMenu.addItem(withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        mainMenu.addItem(Self.submenuItem(windowMenu))
        NSApp.windowsMenu = windowMenu

        NSApp.mainMenu = mainMenu
    }

    private func makeUpdateItem() -> NSMenuItem? {
        guard updater != nil else { return nil }
        let item = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func checkForUpdates() {
        updater?.checkForUpdates()
    }

    private static func submenuItem(_ submenu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
        item.submenu = submenu
        return item
    }

    /// Recovers a dictation that didn't land where expected (e.g. paste was skipped).
    @objc private func copyLastDictation() {
        guard let text = transcriptionStore.recentTranscriptions(limit: 1).first?.text else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func toggleRecording() {
        // The menu item behaves exactly like the toggle shortcut.
        handleShortcut(.togglePressed)
    }

    /// Greys out "Copy Last Dictation" until there's something to copy, and names an update
    /// found in the background.
    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem === copyLastMenuItem {
            return hasLastDictation
        }
        if menuItem.action == #selector(checkForUpdates), let updater {
            menuItem.title = updater.availableVersion.map { "Update to \($0)…" } ?? "Check for Updates…"
            return updater.availableVersion != nil || updater.canCheckForUpdates
        }
        return true
    }

    private var hasLastDictation: Bool {
        !transcriptionStore.recentTranscriptions(limit: 1).isEmpty
    }

    // MARK: Shortcuts

    private var commandTask: Task<Void, Never>?
    private var commandVisible = false

    private func displayCommand(_ state: CommandState) {
        commandVisible = true
        shortcuts.setEscapeActive(true)
        floatingIndicator.showCommand(state) { [weak self] in self?.handleShortcut(.cancel) }
    }

    private func dismissCommand() {
        commandTask?.cancel()
        commandTask = nil
        commandVisible = false
        floatingIndicator.dismissCommand()
        shortcuts.setEscapeActive(controller.state == .recording)
    }

    private func listenForCommand() {
        previewTask?.cancel()
        previewTask = nil
        floatingIndicator.setPreview("")
        floatingIndicator.moveToActiveScreen()
        displayCommand(.listening)
    }

    private func processCommand() {
        displayCommand(.transcribing)
        let generator = CommandPreferences().generator(groqFormatter: groqFormatter,
                                                        routerFormatter: openRouterFormatter)
        commandTask = Task { [weak self] in
            guard let self else { return }
            defer { self.updater?.endProcessing() }
            guard let (samples, rate) = await audioCapture.finishedRecording(),
                  let question = await controller.transcribeQuestion(
                    samples: samples, sampleRate: rate, dictionary: formattingSettings.dictionaryEntries) else {
                if !Task.isCancelled { displayCommand(.failed("No question heard. Check the speech model and try again.")) }
                return
            }
            guard !Task.isCancelled else { return }
            let search = TinyFishSearchProvider(apiKey: APIKeyStore.tinyFish.load() ?? "")
            let router = CommandRouter(defaultCommand: WebSearchCommand(search: search, generator: generator))
            do {
                let result = try await router.route(question).run(question) { [weak self] state in
                    if !Task.isCancelled { self?.displayCommand(state) }
                }
                if !Task.isCancelled { displayCommand(.finished(result)) }
            } catch {
                if !Task.isCancelled {
                    displayCommand(.failed((error as? SearchError)?.errorDescription ?? "Search failed. Try again."))
                }
            }
        }
    }

    private func handleShortcut(_ event: ShortcutEvent) {
        // Only the Fn prefix of a command may convert a pending push-to-talk capture.
        if event == .commandPressed, controller.state == .recording,
           !(shortcuts.holdShortcut.isFunctionKeyAlone && shortcuts.commandShortcut.usesFunctionKey) {
            return
        }
        if controller.state == .idle && commandVisible {
            switch event {
            case .cancel:
                dismissCommand()
                return
            case .holdPressed, .commandPressed, .togglePressed: dismissCommand()
            default: break
            }
        }
        switch controller.handle(event) {
        case .started(let mode):
            toggleMenuItem.title = "Stop Recording"
            shortcuts.setEscapeActive(true)
            updater?.setRecording(true)
            if controller.purpose == .command { listenForCommand() }
            else { startPreview() }
            logger.info("Recording started (\(mode == .hold ? "hold" : "toggle", privacy: .public))")
        case .stopped:
            // Counted before the recording ends, so an update can't relaunch in between.
            updater?.beginProcessing()
            recordingEnded()
            if controller.purpose == .command { processCommand() }
            else { processLastRecording() }
        case .becameCommand:
            listenForCommand()
        case .discarded:
            if commandVisible { dismissCommand() }
            recordingEnded()
            audioCapture.discardLastRecording()
            logger.info("Recording discarded")
        case .latched:
            // Push-to-talk became toggle (e.g. Fn held, then Space): keeps recording until
            // the toggle shortcut is pressed again. Esc is already bound.
            logger.info("Hold recording latched into toggle mode")
        case .ignored:
            break
        case .failed(.permissionDenied):
            showPermissionDeniedAlert()
        case .failed(.permissionNotDetermined):
            break // permission request was triggered; user will retry
        case .failed(.recordingFailed(let msg)):
            logger.error("Recording failed: \(msg, privacy: .public)")
        }
    }

    /// Keeps the cached input-device list fresh by watching for device changes (Bluetooth
    /// connecting or switching profile), unless built-in-microphone-only mode is on, which
    /// leaves other audio devices alone entirely.
    private func applyAudioWatching() {
        if formattingSettings.builtInMicrophoneOnly {
            AudioDeviceWatcher.shared.stop()
        } else {
            AudioDevices.cachedInputUIDs.invalidate() // may be stale after time spent unwatched
            AudioDeviceWatcher.shared.start()
        }
    }

    private var previewTask: Task<Void, Never>?

    private var previewEnabled: Bool {
        formattingSettings.dictationPreview && floatingIndicator.isVisible
    }

    private func startPreview() {
        guard previewEnabled else { return }
        previewTask = Task { [weak self] in
            guard let self else { return }
            // Wait for the asynchronous mic start to reset the previous sample buffer.
            await audioQueue.drain()
            var transcript = PreviewTranscript()
            var hasWords = false
            while !Task.isCancelled && audioCapture.isRecording {
                guard previewEnabled else {
                    floatingIndicator.setPreview("")
                    return
                }
                if transcriptionRouter.isReady, let clip = audioCapture.previewAudio() {
                    let result = await transcriptionRouter.transcribe(
                        samples: clip.samples, sampleRate: clip.sampleRate)
                    // A stop, discard or new recording can occur during recognition.
                    guard !Task.isCancelled else { return }
                    let text = result?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                    let preview = transcript.update(text, complete: clip.complete)
                    if !preview.isEmpty && previewEnabled {
                        hasWords = true
                        floatingIndicator.setPreview(preview, mode: formattingSettings.dictationPreviewMode)
                    }
                }
                try? await Task.sleep(for: .milliseconds(hasWords ? 200 : 40))
            }
        }
    }

    private func recordingEnded() {
        previewTask?.cancel()
        previewTask = nil
        floatingIndicator.setPreview("")
        toggleMenuItem.title = "Start Recording"
        shortcuts.setEscapeActive(false)
        updater?.setRecording(false)
    }

    // MARK: Post-recording pipeline

    private func processLastRecording() {
        Task { [weak self] in
            defer { self?.updater?.endProcessing() }
            // Stopping the mic happens off the main thread; wait for it to finish.
            guard let self, let (rawSamples, sampleRate) = await self.audioCapture.finishedRecording() else {
                print("[Pipeline] No in-memory samples available")
                return
            }
            let duration = Double(rawSamples.count) / sampleRate
            print("[Pipeline] Raw capture: \(rawSamples.count) samples, sampleRate=\(sampleRate), duration=\(String(format: "%.2f", duration))s")

            if let result = await self.controller.processRecording(samples: rawSamples, sampleRate: sampleRate) {
                print("[Pipeline] Transcript: \(result.finalText)")
                self.transcriptionStore.insert(result, audioSeconds: duration)
                self.offerReplacementReview(for: result)
                self.watchForCorrections(to: result, audioSeconds: duration)
            } else {
                print("[Pipeline] Transcription returned nil (model not ready or empty result)")
            }
        }
    }

    /// If `result` was just pasted and the dictionary replaced words in it, lets the user
    /// put the spoken words back from the floating indicator. Replacements whose written form
    /// didn't survive formatting are left out, since there'd be nothing to revert.
    private func offerReplacementReview(for result: PipelineResult) {
        // Terminals were already asked before pasting (`TerminalReviewer`), and can't be fixed now.
        guard pasteDelivery.lastPaste?.text == result.finalText, !TerminalApps.isFrontmost,
              let review = ReplacementReview(raw: result.rawText, text: result.finalText,
                                             dictionary: formattingSettings.dictionaryEntries)
        else { return }
        floatingIndicator.showReview(review)
    }

    /// If `result` was just pasted, follows the text box for a while so a word the user fixes
    /// there can be offered for the dictionary.
    private func watchForCorrections(to result: PipelineResult, audioSeconds: TimeInterval) {
        guard formattingSettings.learnFromEdits, floatingIndicator.isVisible, !TerminalApps.isFrontmost,
              let paste = pasteDelivery.lastPaste, paste.text == result.finalText else { return }
        editWatcher.start(pasted: paste.text, raw: result.rawText, audioSeconds: audioSeconds, pid: paste.pid)
    }

    /// Offers corrections the user hasn't ignored and the dictionary doesn't already make.
    private func offerCorrections(_ corrections: [PasteCorrection]) {
        let dictionary = formattingSettings.dictionaryEntries
        floatingIndicator.suggest(corrections.filter { correction in
            !formattingSettings.ignoredCorrections.contains(correction.key)
                && !dictionary.contains { entry in
                    entry.written.caseInsensitiveCompare(correction.written) == .orderedSame
                        && entry.soundsLike.contains { $0.caseInsensitiveCompare(correction.heard) == .orderedSame }
                }
        })
    }

    // MARK: RecordingIndicator
    //
    // `RecordingIndicator`/`PermissionChecking` are plain (non-actor-isolated) protocols in
    // TalkToMyMacCore, called synchronously from `RecorderController`. These four
    // conformance methods are marked `nonisolated` so they can satisfy that synchronous,
    // isolation-agnostic contract; each hops to the main actor itself via
    // `DispatchQueue.main.async` before touching any UI state.

    nonisolated func setRecording(_ recording: Bool) {
        DispatchQueue.main.async { [weak self] in
            if recording, let self {
                self.editWatcher.stop()
                let settings = self.formattingSettings
                if settings.learnFromEdits || settings.fitToSentence, settings.autoPasteEnabled {
                    self.editWatcher.prepareFrontmostApp()
                }
            }
            if let indicator = self?.floatingIndicator {
                if recording {
                    indicator.suggest([])
                    indicator.wake()
                    indicator.closeMenu()
                    indicator.clearReview()
                    indicator.dismissNotice()
                    indicator.moveToActiveScreen()
                    indicator.model.resetLevels()
                }
                indicator.model.phase = recording ? .recording : .idle
            }
            guard let button = self?.statusItem.button else { return }
            if recording {
                let img = NSImage(systemSymbolName: "mic.fill", accessibilityDescription: "Recording")
                button.image = img
                button.contentTintColor = .systemRed
            } else {
                let img = NSImage(systemSymbolName: "mic", accessibilityDescription: "TalkToMyMac")
                button.image = img
                button.contentTintColor = nil
            }
        }
    }

    nonisolated func setProcessing(_ processing: Bool) {
        DispatchQueue.main.async { [weak self] in
            if let model = self?.floatingIndicator?.model {
                if processing {
                    model.phase = .processing
                } else if model.phase == .processing {
                    // Don't clobber a new recording that started while this one was processing.
                    model.phase = .idle
                }
            }
            guard let button = self?.statusItem.button else { return }
            if processing {
                let img = NSImage(systemSymbolName: "waveform", accessibilityDescription: "Processing")
                button.image = img
                button.contentTintColor = .systemOrange
            } else {
                let img = NSImage(systemSymbolName: "mic", accessibilityDescription: "TalkToMyMac")
                button.image = img
                button.contentTintColor = nil
            }
        }
    }

    // MARK: PermissionChecking

    nonisolated func micPermission() -> MicPermission {
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized:            return .authorized
        case .denied, .restricted:   return .denied
        case .notDetermined:         return .notDetermined
        @unknown default:            return .notDetermined
        }
    }

    nonisolated func requestMicPermission() {
        AVCaptureDevice.requestAccess(for: .audio) { _ in }
    }

    @objc private func openSettings() {
        settingsController.showWindow()
    }

    // MARK: Helpers

    private func micPermissionLabel() -> String {
        switch micPermission() {
        case .authorized:      return "Authorized"
        case .denied:          return "Denied"
        case .notDetermined:   return "Not Determined"
        }
    }

    private func showPermissionDeniedAlert() {
        let alert = NSAlert()
        alert.messageText = "Microphone Access Denied"
        alert.informativeText = "TalkToMyMac needs microphone access to record audio. Please grant permission in System Settings → Privacy & Security → Microphone."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Open Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                NSWorkspace.shared.open(url)
            }
        }
    }
}
