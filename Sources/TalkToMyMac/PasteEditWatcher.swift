import AppKit
import ApplicationServices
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
            var tracker = CorrectionTracker(pasted: pasted, raw: raw, isOrdinary: Self.isOrdinary)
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

    /// Whether the spell checker knows the lowercased word. It accepts most capitalized and
    /// mixed-case words, names or not, so those are judged by their lowercase form. Only the user's
    /// main language counts: left to itself it tries them all, and "otel" is Turkish for hotel.
    private static func isOrdinary(_ word: String) -> Bool {
        MainActor.assumeIsolated {
            let checker = NSSpellChecker.shared
            return checker.checkSpelling(of: word.lowercased(), startingAt: 0, language: checker.language(),
                                         wrap: false, inSpellDocumentWithTag: 0, wordCount: nil).length == 0
        }
    }
}

/// Reads the focused text box of one app. Accessibility calls wait on the other app, so they all
/// run on a background queue.
/// `@unchecked Sendable`: `box` is only touched on `queue`.
private final class TextBoxReader: @unchecked Sendable {
    enum Reading: Sendable {
        case text(String)
        /// Nothing readable right now, e.g. the app was too slow to answer.
        case unavailable
        /// The box is gone, lost focus, or must not be read.
        case ended
    }

    private static let queue = DispatchQueue(label: "com.talktomymac.text-box-reader", qos: .utility)
    private static let timeout: Float = 0.25
    /// Longer documents are left alone; comparing them repeatedly isn't worth it.
    private static let maxCharacters = 50_000
    private static let maxNodes = 400

    private let pid: pid_t
    private var box: AXUIElement?

    init(pid: pid_t) {
        self.pid = pid
    }

    static func exposeElectronText(pid: pid_t) {
        queue.async {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, timeout)
            AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
    }

    /// The box's text. With `followingFocus`, a change of focus switches to the new box (an app
    /// may still be setting up its tree); otherwise it ends the reading.
    func read(followingFocus: Bool) async -> Reading {
        await withCheckedContinuation { continuation in
            Self.queue.async { continuation.resume(returning: self.readNow(followingFocus: followingFocus)) }
        }
    }

    private func readNow(followingFocus: Bool) -> Reading {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, Self.timeout)
        if let value = Self.attribute(app, kAXFocusedUIElementAttribute).value,
           CFGetTypeID(value) == AXUIElementGetTypeID() {
            let focused = value as! AXUIElement
            if box == nil || followingFocus {
                box = focused
            } else if let box, !CFEqual(box, focused) {
                return .ended
            }
        }
        guard let box else { return .unavailable }
        AXUIElementSetMessagingTimeout(box, Self.timeout)
        if Self.attribute(box, kAXSubroleAttribute).value as? String == kAXSecureTextFieldSubrole { return .ended }

        let (value, error) = Self.attribute(box, kAXValueAttribute)
        if error == .invalidUIElement { return .ended }
        if error == .cannotComplete { return .unavailable }
        var text = value as? String ?? ""
        // Web-based editors, like Mail's message body, keep their text in child elements.
        if text.isEmpty { text = Self.staticText(in: box) }
        return text.count > Self.maxCharacters ? .ended : .text(text)
    }

    private static func staticText(in root: AXUIElement) -> String {
        var queue = [root], index = 0, parts: [String] = []
        while index < queue.count, index < maxNodes {
            let element = queue[index]
            index += 1
            if attribute(element, kAXRoleAttribute).value as? String == kAXStaticTextRole {
                if let text = attribute(element, kAXValueAttribute).value as? String { parts.append(text) }
            } else if let children = attribute(element, kAXChildrenAttribute).value as? [AXUIElement] {
                queue += children
            }
        }
        return parts.joined(separator: "\n")
    }

    private static func attribute(_ element: AXUIElement, _ name: String) -> (value: CFTypeRef?, error: AXError) {
        var value: CFTypeRef?
        let error = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        return (value, error)
    }
}
