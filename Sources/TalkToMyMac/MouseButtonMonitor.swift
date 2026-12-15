import CoreGraphics
import Foundation
import OSLog
import TalkToMyMacCore

/// Watches for the mouse button bound to start/stop, in any app.
///
/// Uses an *active* `CGEventTap` so the press can be consumed; otherwise a side button would
/// also go back a page in the browser. Like `FunctionKeyMonitor`, it needs Accessibility.
@MainActor
final class MouseButtonMonitor {
    var onPress: (() -> Void)?

    private var press = MouseButtonPress()
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let logger = Logger(subsystem: "com.talktomymac.dictate", category: "MouseButtonMonitor")

    /// Watches for `shortcut`. Returns false if the event tap couldn't be created — in
    /// practice, because Accessibility permission hasn't been granted yet.
    func start(_ shortcut: MouseButtonShortcut) -> Bool {
        press.shortcut = shortcut
        if tap != nil { return true }
        let mask = (1 << CGEventType.otherMouseDown.rawValue) | (1 << CGEventType.otherMouseUp.rawValue)
            | (1 << CGEventType.otherMouseDragged.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, userInfo in
                guard let userInfo else { return Unmanaged.passUnretained(event) }
                // Installed on the main run loop, so the callback runs on the main thread.
                let pass = MainActor.assumeIsolated {
                    let monitor = Unmanaged<MouseButtonMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                    return monitor.shouldPass(type: type, event: event)
                }
                return pass ? Unmanaged.passUnretained(event) : nil
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            logger.error("Could not create event tap — Accessibility permission missing?")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        self.tap = tap
        runLoopSource = source
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        tap = nil
        runLoopSource = nil
        press = MouseButtonPress()
    }

    /// Returns false to consume the event so the focused app never sees it.
    private func shouldPass(type: CGEventType, event: CGEvent) -> Bool {
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // The system disables a tap that's slow; re-arm it.
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        case .otherMouseDown:
            guard press.buttonDown(button) == .toggle else { return true }
            onPress?()
            return false
        case .otherMouseDragged:
            return !press.consumesDrag(button)
        case .otherMouseUp:
            return !press.buttonUp(button)
        default:
            return true
        }
    }
}
