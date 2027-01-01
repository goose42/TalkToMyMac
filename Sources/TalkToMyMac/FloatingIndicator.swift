import AppKit
import Observation
import SwiftUI
import TalkToMyMacCore

// MARK: - Model

/// What the floating indicator is showing. Driven by `AppDelegate`'s `RecordingIndicator`
/// conformance, plus live input levels pushed from `AudioCapture` while recording, and any
/// `IndicatorNotice` presented through `FloatingIndicatorController`.
@MainActor
@Observable
final class FloatingIndicatorModel {
    enum Phase: Equatable {
        /// App running, nothing happening: a small resting dot.
        case idle
        /// Mic is live: expands into a waveform of the input level.
        case recording
        /// Transcribing/formatting a finished recording.
        case processing
    }

    static let barCount = 24

    var phase: Phase = .idle {
        didSet {
            if phase != .recording { previewLayout = DictationPreviewLayout() }
        }
    }
    var previewLayout = DictationPreviewLayout()
    var previewText = ""
    /// Most recent input levels (0…1), oldest first — one per waveform bar.
    private(set) var levels = [Float](repeating: 0, count: barCount)

    func push(_ newLevels: [Float]) {
        levels.append(contentsOf: newLevels)
        levels.removeFirst(max(levels.count - Self.barCount, 0))
    }

    func resetLevels() {
        levels = [Float](repeating: 0, count: Self.barCount)
    }

    /// Dictionary replacements in the last paste that the user can still undo, and which
    /// occurrences (indices into `review.occurrences`) they've put back. While set, the idle dot becomes a pill showing the count.
    private(set) var review: ReplacementReview?
    private(set) var reverted: Set<Int> = []
    var isPickerOpen = false
    /// True while the text hasn't been pasted yet and the picker is waiting for Paste or
    /// Cancel; false when it's offering to fix a paste that already happened.
    private(set) var isBeforePaste = false

    /// The pasted text as it currently reads, given the user's choices.
    var currentText: String? { review?.text(reverting: reverted) }

    func show(_ review: ReplacementReview, beforePaste: Bool = false) {
        self.review = review
        reverted = []
        isBeforePaste = beforePaste
        isPickerOpen = beforePaste
    }

    func clearReview() {
        review = nil
        reverted = []
        isBeforePaste = false
        isPickerOpen = false
    }

    func setReverted(_ occurrence: Int, _ isReverted: Bool) {
        if isReverted { reverted.insert(occurrence) } else { reverted.remove(occurrence) }
    }

    /// A message for the user. While set and idle, the dot grows to show it with a
    /// countdown bar; it outranks the review pill, which returns once it's dismissed.
    private(set) var notice: IndicatorNotice?

    func show(_ notice: IndicatorNotice) {
        self.notice = notice
    }

    /// Dismisses the notice; with an `id`, only if that notice is still the one showing.
    func dismissNotice(_ id: UUID? = nil) {
        guard id == nil || notice?.id == id else { return }
        notice = nil
    }

    static let noticeSize = CGSize(width: 280, height: 68)

    /// Size of the visible capsule right now. Also the draggable area.
    var capsuleSize: CGSize {
        if phase == .recording, !previewText.isEmpty { return previewLayout.size }
        guard phase == .idle else { return phase.capsuleSize }
        if notice != nil { return Self.noticeSize }
        return review != nil ? CGSize(width: 28, height: 20) : phase.capsuleSize
    }
}

extension FloatingIndicatorModel.Phase {
    /// Size of the visible capsule in each phase, without a replacement review.
    var capsuleSize: CGSize {
        switch self {
        case .idle:       CGSize(width: 12, height: 12)
        case .recording:  CGSize(width: 148, height: 34)
        case .processing: CGSize(width: 34, height: 34)
        }
    }
}

// MARK: - Window

/// A small always-on-top overlay that shows the app is running, and grows into a live
/// waveform while recording. Sits at the bottom centre of the screen until dragged, after
/// which it stays wherever it was put (remembered across launches).
///
/// It's a borderless, non-activating panel, so it never steals focus from the app being
/// dictated into (which would break paste-at-cursor). It only accepts the mouse while the
/// pointer is over the visible capsule; the rest of the panel stays click-through.
///
/// After a paste with dictionary replacements, clicking the capsule (without dragging) opens
/// a picker above it for putting back the words actually spoken. The offer lasts until the
/// user types or clicks in another app, since either could move the cursor away from the
/// pasted text.
///
/// For terminals, where a paste can't be fixed afterwards, the picker instead opens before
/// pasting, with Paste and Cancel buttons (see `askBeforePaste`).
///
/// Clicking the plain dot (or right-clicking / Control-clicking it at any time) opens the
/// widget menu: copy the last dictation, start or stop recording, and hide the indicator for
/// an hour. Hiding ends early when a recording starts (see `wake()`).
///
/// It's also where the app tells the user things: `present(_:)` grows the dot into a card
/// for the notice's duration, with a bar counting down, then shrinks it back. Clicking the
/// card dismisses it early.
@MainActor
final class FloatingIndicatorController: NSObject {
    let model = FloatingIndicatorModel()
    /// Rewrites the pasted text from the first string to the second in the app it went
    /// into. Returns false if it couldn't, which ends the review.
    var rewritePaste: ((String, String) -> Bool)?
    /// Called with the user's answer to a suggested dictionary word: add it, or ignore it.
    var answerSuggestion: ((PasteCorrection, _ add: Bool) -> Void)?
    /// Widget menu actions, supplied by `AppDelegate`.
    var copyLastTranscript: (() -> Void)?
    var toggleRecording: (() -> Void)?
    var hasLastTranscript: (() -> Bool)?
    private let panel: NSPanel
    private lazy var commandPanel = CommandPanel()

    func showCommand(_ state: CommandState, dismiss: @escaping () -> Void) {
        let host = NSHostingView(rootView: CommandPanelView(state: state, dismiss: dismiss))
        let size: CGSize
        switch state {
        case .finished:
            size = CGSize(width: 460, height: min(480, (panel.screen?.visibleFrame.height ?? 600) - 90))
        case .failed:
            size = CGSize(width: 380, height: 138)
        default:
            size = CGSize(width: 245, height: 54)
        }
        host.sizingOptions = []
        commandPanel.contentView = host
        positionAbove(commandPanel, size: size)
        commandPanel.orderFrontRegardless()
    }

    func dismissCommand() {
        commandPanel.orderOut(nil)
        commandPanel.contentView = nil
    }

    private let pickerPanel: NSPanel
    private let menuPanel: NSPanel
    private let suggestionPanel: NSPanel
    /// Dictionary words waiting to be offered; the first is on screen.
    private var suggestions: [PasteCorrection] = []
    private var suggestionTimeout: Task<Void, Never>?
    /// How long a suggestion stays up before it goes away unanswered.
    private static let suggestionDuration: Duration = .seconds(20)
    /// Hidden-for-a-while state, in memory only; relaunching shows the dot again.
    private var snooze = IndicatorSnooze()
    private var wakeTask: Task<Void, Never>?
    /// Resumes the paused pipeline with the text to paste, or nil to paste nothing.
    private var pendingPaste: ((String?) -> Void)?
    private var mouseMonitors: [Any] = []
    /// Set while we move the panel ourselves, so only user drags get saved as a position.
    private var isPlacingProgrammatically = false

    /// Initial room for the preview plus its shadow; the rest is click-through.
    private static let panelSize = NSSize(width: 376, height: 98)
    /// Gap between the capsule and the bottom of the panel (room for its shadow).
    fileprivate static let capsuleBottomPadding: CGFloat = 6
    /// Gap between the indicator and the Dock (or screen edge, if the Dock is hidden).
    private static let bottomMargin: CGFloat = 8
    /// Extra grab area around the capsule — the idle dot alone is a tiny target.
    private static let hitSlop: CGFloat = 6
    private static let visibleKey = "floatingIndicatorVisible"
    /// The bottom centre of the panel, so the position survives changes to `panelSize`.
    private static let anchorKey = "floatingIndicatorAnchor"
    /// The panel's bottom-left corner, saved by versions with a 180-point-wide panel.
    private static let legacyOriginKey = "floatingIndicatorOrigin"
    private static let legacyPanelWidth: CGFloat = 180

    var isVisible: Bool {
        get { UserDefaults.standard.object(forKey: Self.visibleKey) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: Self.visibleKey)
            applyVisibility()
        }
    }

    /// Where the user dragged the panel to; `nil` means "default spot on the active screen".
    private var savedOrigin: NSPoint? {
        get {
            UserDefaults.standard.string(forKey: Self.anchorKey).map(NSPointFromString)
                .map { NSPoint(x: $0.x - panel.frame.width / 2, y: $0.y) }
        }
        set {
            if let newValue {
                let anchor = NSPoint(x: newValue.x + panel.frame.width / 2, y: newValue.y)
                UserDefaults.standard.set(NSStringFromPoint(anchor), forKey: Self.anchorKey)
            } else {
                UserDefaults.standard.removeObject(forKey: Self.anchorKey)
            }
        }
    }

    /// Converts a corner saved by an older version into an anchor, keeping the dot in place.
    private static func migrateLegacyOrigin() {
        let defaults = UserDefaults.standard
        guard let legacy = defaults.string(forKey: legacyOriginKey).map(NSPointFromString) else { return }
        defaults.removeObject(forKey: legacyOriginKey)
        guard defaults.string(forKey: anchorKey) == nil else { return }
        let anchor = NSPoint(x: legacy.x + legacyPanelWidth / 2, y: legacy.y)
        defaults.set(NSStringFromPoint(anchor), forKey: anchorKey)
    }

    override init() {
        panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.panelSize),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        pickerPanel = Self.makeOverlayPanel()
        menuPanel = Self.makeOverlayPanel()
        suggestionPanel = Self.makeOverlayPanel()
        super.init()

        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false // the SwiftUI capsule draws its own
        // Above everything — normal and floating windows, the Dock, the menu bar, and open
        // menus — so it's never hidden. Safe because it's tiny and mostly click-through.
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.acceptsMouseMovedEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        // Follow the user across Spaces and over full-screen apps.
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        pickerPanel.collectionBehavior = panel.collectionBehavior
        menuPanel.collectionBehavior = panel.collectionBehavior
        suggestionPanel.collectionBehavior = panel.collectionBehavior

        let host = NSHostingView(rootView: FloatingIndicatorView(model: model))
        // Only the controller resizes the panel, preserving its bottom centre.
        host.sizingOptions = []
        host.frame = NSRect(origin: .zero, size: Self.panelSize)
        panel.contentView = host

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersChanged),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(panelDidMove),
            name: NSWindow.didMoveNotification,
            object: panel
        )
        installMouseMonitors()

        Self.migrateLegacyOrigin()
        restorePosition()
        applyVisibility()
    }

    /// A borderless, non-activating overlay that floats above everything, for popups that
    /// open from the capsule.
    private static func makeOverlayPanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .screenSaver
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        return panel
    }

    /// Re-centres on whichever screen the mouse is on, so the indicator appears where the
    /// user is working. Does nothing once the user has dragged it somewhere themselves.
    func moveToActiveScreen() {
        guard savedOrigin == nil else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        guard let visible = screen?.visibleFrame else { return }
        place(at: NSPoint(
            x: visible.midX - panel.frame.width / 2,
            y: visible.minY + Self.bottomMargin
        ))
    }

    /// Keep the bottom centre stable as the content and its transparent host grow.
    func setPreview(_ text: String, mode: DictationPreviewMode = .latestSentence) {
        let frame = panel.frame
        var layout = model.previewLayout
        if text.isEmpty || !mode.expands {
            layout = DictationPreviewLayout()
        } else if let visible = panel.screen?.visibleFrame {
            let side = min(frame.midX - visible.minX, visible.maxX - frame.midX)
            let limit = CGSize(width: floor(2 * (side - 8)), height: floor(visible.maxY - frame.minY - 14))
            layout.fit(limit: limit) { width in
                let label = PreviewLabel(text: text).fixedSize(horizontal: false, vertical: true)
                    .frame(width: width)
                return NSHostingView(rootView: label).fittingSize.height
            }
        }
        let size = CGSize(width: max(Self.panelSize.width, layout.size.width + 40),
                          height: max(Self.panelSize.height, layout.size.height + 16))
        if size != frame.size {
            let origin = NSPoint(x: frame.midX - size.width / 2, y: frame.minY)
            isPlacingProgrammatically = true
            panel.setFrame(NSRect(origin: origin, size: size), display: true)
            isPlacingProgrammatically = false
        }
        model.previewLayout = layout
        model.previewText = mode.text(from: text)
        updateClickThrough()
    }

    /// Shows `notice` in place of the dot until it expires or is clicked away, replacing any
    /// notice already showing. Ignored while the indicator is hidden.
    func showNotice(_ notice: IndicatorNotice) {
        guard isShowing else { return }
        model.show(notice)
        updatePicker()
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(notice.expiresAt.timeIntervalSinceNow, 0)))
            self?.dismissNotice(notice.id)
        }
    }

    /// Dismisses the notice; with an `id`, only if that notice is still the one showing.
    func dismissNotice(_ id: UUID? = nil) {
        guard model.notice != nil else { return }
        model.dismissNotice(id)
        updatePicker()
    }

    /// Offers `review` from the indicator. Ignored while the indicator is hidden.
    func showReview(_ review: ReplacementReview) {
        guard isShowing else { return }
        model.show(review)
        updatePicker()
    }

    /// Opens the picker for `review` before anything is pasted, and calls `completion` with
    /// the chosen text on Paste, or nil on Cancel or if a new recording starts first.
    func askBeforePaste(_ review: ReplacementReview, completion: @escaping (String?) -> Void) {
        finishPendingPaste(paste: false)
        pendingPaste = completion
        model.show(review, beforePaste: true)
        updatePicker()
    }

    /// Ends the review; one still waiting to paste is cancelled.
    func clearReview() {
        guard pendingPaste == nil else {
            finishPendingPaste(paste: false)
            return
        }
        model.clearReview()
        updatePicker()
    }

    private func finishPendingPaste(paste: Bool) {
        guard let completion = pendingPaste else { return }
        pendingPaste = nil
        let text = paste ? model.currentText : nil
        model.clearReview()
        updatePicker()
        completion(text)
    }

    /// Uses the dragged-to position if it's still on a connected screen; otherwise falls
    /// back to the default spot (e.g. the display it was on has been unplugged).
    private func restorePosition() {
        if let origin = savedOrigin, isOnAnyScreen(origin) {
            place(at: origin)
        } else {
            savedOrigin = nil
            moveToActiveScreen()
        }
    }

    private func place(at origin: NSPoint) {
        isPlacingProgrammatically = true
        panel.setFrameOrigin(origin)
        isPlacingProgrammatically = false
    }

    /// Whether the resting dot would be visible on some screen with the panel at `origin`.
    private func isOnAnyScreen(_ origin: NSPoint) -> Bool {
        let dotCentre = NSPoint(
            x: origin.x + panel.frame.width / 2,
            y: origin.y + Self.capsuleBottomPadding + FloatingIndicatorModel.Phase.idle.capsuleSize.height / 2
        )
        return NSScreen.screens.contains { $0.frame.contains(dotCentre) }
    }

    /// Whether the indicator is on screen: enabled in Settings and not hidden for a while.
    private var isShowing: Bool { isVisible && !snooze.isSnoozed() }

    /// Hides the indicator for `IndicatorSnooze.hideDuration`, or until the next recording.
    func hideForAnHour() {
        snooze.snooze(for: IndicatorSnooze.hideDuration)
        closeMenu()
        clearReview()
        dismissNotice()
        suggest([])
        applyVisibility()
        wakeTask?.cancel()
        wakeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(IndicatorSnooze.hideDuration))
            guard !Task.isCancelled else { return }
            self?.wake()
        }
    }

    /// Brings back an indicator hidden for a while.
    func wake() {
        wakeTask?.cancel()
        wakeTask = nil
        snooze.wake()
        applyVisibility()
    }

    private func applyVisibility() {
        if isShowing {
            panel.orderFrontRegardless()
        } else {
            panel.orderOut(nil)
        }
    }

    // MARK: Dragging

    /// The capsule's current rect in screen coordinates, padded for easier grabbing.
    private var capsuleScreenRect: NSRect {
        let size = model.capsuleSize
        let frame = panel.frame
        return NSRect(
            x: frame.midX - size.width / 2,
            y: frame.minY + Self.capsuleBottomPadding,
            width: size.width,
            height: size.height
        ).insetBy(dx: -Self.hitSlop, dy: -Self.hitSlop)
    }

    /// Makes the panel clickable only while the pointer is over the capsule. Global
    /// monitors see the pointer while it's over other apps; the local one sees it while
    /// it's over our own panel (and handles the drag itself).
    private func installMouseMonitors() {
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged], handler: { [weak self] _ in
            self?.updateClickThrough()
        }) {
            mouseMonitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            guard let self else { return event }
            if event.type == .rightMouseDown, event.window === self.panel {
                self.handleClick(isSecondary: true)
                return nil
            }
            if event.type == .leftMouseDown, event.window === self.panel {
                // Runs the system window-drag loop until the mouse is released; `panelDidMove`
                // saves where it lands. A press that didn't move it is a click.
                let origin = self.panel.frame.origin
                self.panel.performDrag(with: event)
                if self.panel.frame.origin == origin {
                    self.handleClick(isSecondary: event.modifierFlags.contains(.control))
                }
                return nil
            }
            self.updateClickThrough()
            return event
        }) {
            mouseMonitors.append(local)
        }
        // Global monitors only see events bound for other apps, so any of these means the
        // user is working there again. Our own synthesized keystrokes are tagged and skipped.
        if let other = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            guard let self,
                  event.cgEvent?.getIntegerValueField(.eventSourceUserData) != PasteDelivery.syntheticEventTag
            else { return }
            self.closeMenu()
            // Nothing's been pasted yet while waiting to paste, so there's no cursor to lose.
            guard self.model.review != nil, self.pendingPaste == nil else { return }
            self.clearReview()
        }) {
            mouseMonitors.append(other)
        }
    }

    // MARK: Replacement picker

    /// Shows, hides or resizes the picker to match the model, just above the capsule.
    private func updatePicker() {
        guard model.isPickerOpen, model.review != nil else {
            pickerPanel.orderOut(nil)
            return
        }
        closeMenu()
        let host = PickerHostingView(rootView: ReplacementPickerView(
            model: model,
            choose: { [weak self] occurrence, revert in self?.choose(occurrence, revert: revert) },
            finish: { [weak self] paste in self?.finishPendingPaste(paste: paste) }
        ))
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        pickerPanel.contentView = host
        positionAbove(pickerPanel, size: size)
        pickerPanel.orderFrontRegardless()
    }

    /// Places `popup` just above the capsule, kept inside the visible screen area.
    private func positionAbove(_ popup: NSPanel, size: CGSize) {
        let capsuleTop = panel.frame.minY + Self.capsuleBottomPadding + model.capsuleSize.height
        var origin = NSPoint(x: panel.frame.midX - size.width / 2, y: capsuleTop + 6)
        if let visible = (panel.screen ?? NSScreen.main)?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
            origin.y = min(origin.y, visible.maxY - size.height)
        }
        popup.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    // MARK: Dictionary suggestions

    /// Offers `corrections` one at a time above the capsule, replacing any still unanswered; an
    /// empty list withdraws them. Ignored while recording or while the indicator is hidden.
    func suggest(_ corrections: [PasteCorrection]) {
        let offered = isShowing && model.phase != .recording ? corrections : []
        guard offered != suggestions else { return }
        suggestions = offered
        showNextSuggestion()
    }

    private func showNextSuggestion() {
        suggestionTimeout?.cancel()
        guard let suggestion = suggestions.first else {
            suggestionPanel.orderOut(nil)
            return
        }
        let host = PickerHostingView(rootView: SuggestionView(suggestion: suggestion) { [weak self] add in
            self?.answerSuggestion?(suggestion, add)
            self?.advanceSuggestion(past: suggestion)
        })
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        suggestionPanel.contentView = host
        positionAbove(suggestionPanel, size: size)
        suggestionPanel.orderFrontRegardless()
        suggestionTimeout = Task { [weak self] in
            try? await Task.sleep(for: Self.suggestionDuration)
            guard !Task.isCancelled else { return }
            self?.advanceSuggestion(past: suggestion)
        }
    }

    private func advanceSuggestion(past suggestion: PasteCorrection) {
        guard suggestions.first == suggestion else { return }
        suggestions.removeFirst()
        showNextSuggestion()
    }

    // MARK: Widget menu

    private func handleClick(isSecondary: Bool) {
        if menuPanel.isVisible {
            closeMenu()
            return
        }
        switch IndicatorClick.action(isSecondary: isSecondary, hasNotice: model.notice != nil,
                                     hasReview: model.review != nil, isBeforePaste: model.isBeforePaste) {
        case .openMenu:      openMenu()
        case .dismissNotice: dismissNotice()
        case .togglePicker:
            closeMenu()
            model.isPickerOpen.toggle()
            updatePicker()
        case .none:          break
        }
    }

    private func openMenu() {
        if model.isPickerOpen {
            model.isPickerOpen = false
            updatePicker()
        }
        let items = WidgetMenu.items(isRecording: model.phase == .recording,
                                     hasLastTranscript: hasLastTranscript?() ?? false)
        let host = PickerHostingView(rootView: WidgetMenuView(items: items) { [weak self] action in
            self?.perform(action)
        })
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        menuPanel.contentView = host
        menuPanel.setAccessibilityRole(.menu)
        positionAbove(menuPanel, size: size)
        menuPanel.orderFrontRegardless()
    }

    func closeMenu() {
        guard menuPanel.isVisible else { return }
        menuPanel.orderOut(nil)
    }

    private func perform(_ action: WidgetMenuAction) {
        closeMenu()
        switch action {
        case .copyLastTranscript: copyLastTranscript?()
        case .toggleRecording:    toggleRecording?()
        case .hideForAnHour:      hideForAnHour()
        }
    }

    private func choose(_ occurrence: Int, revert: Bool) {
        guard let old = model.currentText, model.reverted.contains(occurrence) != revert else { return }
        model.setReverted(occurrence, revert)
        guard !model.isBeforePaste else { return }
        guard let new = model.currentText, rewritePaste?(old, new) == true else {
            clearReview()
            return
        }
    }

    private func updateClickThrough() {
        let overCapsule = capsuleScreenRect.contains(NSEvent.mouseLocation)
        if panel.ignoresMouseEvents == overCapsule {
            panel.ignoresMouseEvents = !overCapsule
        }
    }

    @objc private func panelDidMove() {
        if pickerPanel.isVisible { updatePicker() }
        if menuPanel.isVisible { openMenu() }
        if suggestionPanel.isVisible { positionAbove(suggestionPanel, size: suggestionPanel.frame.size) }
        guard !isPlacingProgrammatically else { return }
        savedOrigin = panel.frame.origin
    }

    @objc private func screenParametersChanged() {
        restorePosition()
    }
}

// MARK: - Views

private struct PreviewLabel: View {
    let text: String

    var body: some View {
        Text(verbatim: text)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
    }
}

private struct FloatingIndicatorView: View {
    let model: FloatingIndicatorModel

    var body: some View {
        ZStack {
            switch model.phase {
            case .idle:
                if let notice = model.notice {
                    NoticeCard(notice: notice)
                        .transition(.opacity)
                } else if let review = model.review {
                    Text("\(review.occurrences.count)")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .transition(.opacity)
                }
            case .recording:
                VStack(spacing: 4) {
                    if !model.previewText.isEmpty {
                        PreviewLabel(text: model.previewText)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(height: model.previewLayout.textHeight, alignment: .bottom)
                            .clipped()
                            .padding(.horizontal, 12)
                    }
                    HStack(spacing: 8) {
                        Circle()
                            .fill(.red)
                            .frame(width: 8, height: 8)
                        WaveformBars(levels: model.levels)
                            // Reserve the tallest bar so volume never shifts the text.
                            .frame(height: 22)
                    }
                }
                .transition(.opacity)
            case .processing:
                ProcessingSpinner()
                    .transition(.opacity)
            }
        }
        .frame(width: model.capsuleSize.width, height: model.capsuleSize.height)
        .background(shape.fill(.black.opacity(0.72)))
        .overlay(shape.strokeBorder(.white.opacity(0.4), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
        .animation(.spring(duration: 0.35, bounce: 0.25), value: model.capsuleSize)
        // Grow upward from the resting spot rather than from the panel's centre.
        .padding(.bottom, FloatingIndicatorController.capsuleBottomPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }

    /// A capsule at every size the indicator had before notices; the taller notice card
    /// keeps the same corners rather than becoming a lozenge.
    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: min(model.capsuleSize.height / 2, 17), style: .continuous)
    }
}

/// An `IndicatorNotice` inside the grown capsule: icon, title and message, with a bar along
/// the bottom shrinking as its time runs out.
private struct NoticeCard: View {
    let notice: IndicatorNotice

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint)
                VStack(alignment: .leading, spacing: 2) {
                    Text(notice.title)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(notice.message)
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            Spacer(minLength: 0)
            TimelineView(.animation) { context in
                GeometryReader { geometry in
                    Capsule()
                        .fill(tint.opacity(0.25))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(tint)
                                .frame(width: geometry.size.width * notice.remainingFraction(at: context.date))
                        }
                }
            }
            .frame(height: 3)
        }
        .padding(.horizontal, 12)
        .padding(.top, 9)
        .padding(.bottom, 7)
    }

    private var symbol: String {
        switch notice.style {
        case .info:    return "info.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error:   return "xmark.octagon.fill"
        }
    }

    private var tint: Color {
        switch notice.style {
        case .info:    return .blue
        case .warning: return .yellow
        case .error:   return .red
        }
    }
}

private struct WaveformBars: View {
    let levels: [Float]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(levels.indices, id: \.self) { i in
                Capsule()
                    .fill(.white)
                    .frame(width: 2.5, height: 3 + CGFloat(levels[i]) * 19)
            }
        }
        .animation(.linear(duration: 0.08), value: levels)
    }
}

private struct ProcessingSpinner: View {
    var body: some View {
        TimelineView(.animation) { context in
            let turns = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
            Circle()
                .trim(from: 0, to: 0.7)
                .stroke(.orange, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .frame(width: 14, height: 14)
                .rotationEffect(.degrees(turns * 360))
        }
    }
}

/// Lets the picker's buttons respond to the first click, since its panel never becomes key.
private final class PickerHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// One group per replaced occurrence, shown in a few words of context: the dictionary's
/// written form or what was actually said. White on black, like the capsule.
private struct ReplacementPickerView: View {
    let model: FloatingIndicatorModel
    let choose: (_ occurrence: Int, _ revert: Bool) -> Void
    /// Before pasting: Paste (true) or Cancel (false).
    let finish: (_ paste: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let review = model.review {
                ForEach(review.occurrences.indices, id: \.self) { index in
                    let occurrence = review.occurrences[index]
                    let reverted = model.reverted.contains(index)
                    let context = review.context(of: index)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(context.before)\(Text(reverted ? occurrence.original : occurrence.written).bold().foregroundStyle(.white))\(context.after)")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.6))
                            .lineLimit(2)
                            .frame(maxWidth: 260, alignment: .leading)
                        option(occurrence.written, selected: !reverted) { choose(index, false) }
                        option(occurrence.original, note: "original", selected: reverted) { choose(index, true) }
                    }
                }
            }
            if model.isBeforePaste {
                HStack(spacing: 8) {
                    Spacer()
                    Button("Cancel") { finish(false) }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white.opacity(0.6))
                    Button { finish(true) } label: {
                        Text("Paste")
                            .foregroundStyle(.black)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3)
                            .background(Capsule().fill(.white))
                    }
                    .buttonStyle(.plain)
                }
                .font(.system(size: 12, weight: .medium))
            }
        }
        .padding(12)
        .frame(minWidth: 160, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.72)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.4), lineWidth: 1))
        .fixedSize()
    }

    private func option(_ word: String, note: String? = nil, selected: Bool,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 11))
                Text(word)
                if let note {
                    Text("(\(note))").foregroundStyle(.white.opacity(0.6))
                }
            }
            .font(.system(size: 13))
            .foregroundStyle(.white)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Asks whether to add a word the user just fixed by hand to the dictionary. Styled like the
/// replacement picker.
private struct SuggestionView: View {
    let suggestion: PasteCorrection
    /// Add (true) or ignore (false).
    let answer: (_ add: Bool) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Always replace “\(suggestion.heard)” with “\(suggestion.written)”?")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white)
            if suggestion.replacesOrdinaryWords {
                Text("“\(suggestion.heard)” will be replaced even when you mean it.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.75))
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Ignore") { answer(false) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.75))
                    .help("Don’t suggest this again")
                Button { answer(true) } label: {
                    Text("Add to Dictionary")
                        .foregroundStyle(.black)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(.white))
                }
                .buttonStyle(.plain)
            }
            .font(.system(size: 12, weight: .medium))
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(12)
        .frame(width: 280, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.72)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.4), lineWidth: 1))
    }
}

/// The widget menu's rows: icon and title, white on black like the capsule, with a hover
/// highlight. Disabled rows are dimmed and ignore clicks.
private struct WidgetMenuView: View {
    let items: [WidgetMenuItem]
    let choose: (WidgetMenuAction) -> Void
    @State private var hovered: WidgetMenuAction?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(items, id: \.action) { item in
                Button { choose(item.action) } label: {
                    HStack(spacing: 8) {
                        Image(systemName: item.symbol)
                            .font(.system(size: 12))
                            .frame(width: 16)
                        Text(item.title)
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(item.isEnabled ? 1 : 0.4))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(.white.opacity(item.isEnabled && hovered == item.action ? 0.15 : 0)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!item.isEnabled)
                .onHover { inside in hovered = inside ? item.action : nil }
                .accessibilityLabel(item.title)
            }
        }
        .padding(6)
        .frame(minWidth: 190, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(.black.opacity(0.72)))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.4), lineWidth: 1))
        .fixedSize()
    }
}

// MARK: - Notices

extension FloatingIndicatorController: NoticePresenting {
    /// Callable from the recording pipeline's threads; hops to the main actor.
    nonisolated func present(_ notice: IndicatorNotice) {
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated { self?.showNotice(notice) }
        }
    }
}
