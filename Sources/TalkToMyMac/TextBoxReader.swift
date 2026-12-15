import ApplicationServices
import Foundation
import TalkToMyMacCore

/// Reads the focused text box of one app. Accessibility calls wait on the other app, so they all
/// run on a background queue.
/// `@unchecked Sendable`: `box` is only touched on `queue`.
final class TextBoxReader: @unchecked Sendable {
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

    // MARK: Around the cursor

    private static let cursorQueue = DispatchQueue(label: "com.talktomymac.cursor-context", qos: .userInitiated)

    /// The text around the cursor in the app's focused text box, or nil if it can't be read or
    /// is a password.
    static func cursorContext(pid: pid_t) async -> CursorContext? {
        await withCheckedContinuation { continuation in
            cursorQueue.async { continuation.resume(returning: cursorContextNow(pid: pid)) }
        }
    }

    private static func cursorContextNow(pid: pid_t) -> CursorContext? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        guard let value = attribute(app, kAXFocusedUIElementAttribute).value,
              CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let box = value as! AXUIElement
        AXUIElementSetMessagingTimeout(box, timeout)
        guard attribute(box, kAXSubroleAttribute).value as? String != kAXSecureTextFieldSubrole else { return nil }
        return rangeContext(in: box) ?? markerContext(in: box)
    }

    /// For ordinary text boxes, which give the cursor as a character range.
    private static func rangeContext(in box: AXUIElement) -> CursorContext? {
        guard let value = attribute(box, kAXSelectedTextRangeAttribute).value,
              CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var selection = CFRange()
        guard AXValueGetValue(value as! AXValue, .cfRange, &selection),
              selection.location >= 0, selection.length >= 0 else { return nil }

        // Only the text near the cursor, so a long document isn't copied over.
        if let count = attribute(box, kAXNumberOfCharactersAttribute).value as? Int, count > 0,
           selection.location <= count, selection.length <= count - selection.location {
            let end = selection.location + selection.length
            let start = max(0, selection.location - CursorContext.reach)
            if let before = string(in: box, from: start, to: selection.location),
               let after = string(in: box, from: end, to: min(count, end + CursorContext.reach)) {
                return CursorContext(before: before, after: after)
            }
        }
        // A web-based editor can report an empty value here and keep its text in child elements.
        guard let text = attribute(box, kAXValueAttribute).value as? String, !text.isEmpty else { return nil }
        return CursorContext(text: text, selection: NSRange(location: selection.location, length: selection.length))
    }

    private static func string(in box: AXUIElement, from start: Int, to end: Int) -> String? {
        guard start < end else { return "" }
        var range = CFRange(location: start, length: end - start)
        guard let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        return attribute(box, kAXStringForRangeParameterizedAttribute, parameter) as? String
    }

    /// For WebKit editors, like Mail's message body, which give the cursor as opaque markers.
    private static func markerContext(in box: AXUIElement) -> CursorContext? {
        guard let selection = attribute(box, "AXSelectedTextMarkerRange").value,
              CFGetTypeID(selection) == AXTextMarkerRangeGetTypeID(),
              let start = attribute(box, "AXStartTextMarker").value, CFGetTypeID(start) == AXTextMarkerGetTypeID(),
              let end = attribute(box, "AXEndTextMarker").value, CFGetTypeID(end) == AXTextMarkerGetTypeID()
        else { return nil }
        let range = selection as! AXTextMarkerRange
        let before = AXTextMarkerRangeCreate(nil, start as! AXTextMarker, AXTextMarkerRangeCopyStartMarker(range))
        let after = AXTextMarkerRangeCreate(nil, AXTextMarkerRangeCopyEndMarker(range), end as! AXTextMarker)
        guard let textBefore = attribute(box, "AXStringForTextMarkerRange", before) as? String,
              let textAfter = attribute(box, "AXStringForTextMarkerRange", after) as? String else { return nil }
        return CursorContext(before: textBefore, after: textAfter)
    }

    private static func attribute(_ element: AXUIElement, _ name: String, _ parameter: CFTypeRef) -> CFTypeRef? {
        var value: CFTypeRef?
        AXUIElementCopyParameterizedAttributeValue(element, name as CFString, parameter, &value)
        return value
    }

    // MARK: Helpers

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
