import AppKit
import SwiftUI
import TalkToMyMacCore

/// Click it, then press a mouse button to bind it. Esc cancels; the clear button unbinds.
///
/// Uses a *local* `NSEvent` monitor, so the pointer has to be over this app's window.
struct MouseButtonRecorderView: View {
    let shortcut: MouseButtonShortcut?
    /// Registration problem reported by `ShortcutManager`.
    let registrationError: String?
    /// Called when listening starts/stops, so the bound button can be released meanwhile —
    /// otherwise pressing it would start a recording instead of being captured.
    let onListeningChanged: (Bool) -> Void
    /// Applies the new button, or nil for none; returns an error message if it was rejected.
    let onChange: (MouseButtonShortcut?) -> String?

    @State private var isListening = false
    @State private var monitor: Any?
    @State private var captureError: String?

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                if shortcut != nil, !isListening {
                    Button {
                        captureError = onChange(nil)
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help("Remove mouse button")
                    .accessibilityLabel("Remove mouse button")
                }
                Button(action: toggleListening) {
                    Text(isListening ? "Press mouse button…" : shortcut?.displayString ?? "None")
                        .font(.system(.body, design: .rounded).weight(.medium))
                        .frame(minWidth: 120)
                }
                .buttonStyle(.bordered)
                .tint(isListening ? .accentColor : nil)
                .help(isListening
                      ? "Press a mouse button with the pointer over this window, or Esc to cancel"
                      : "Click to change")
            }

            if let message = captureError ?? registrationError {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.trailing)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear(perform: stopListening)
    }

    private func toggleListening() {
        isListening ? stopListening() : startListening()
    }

    private func startListening() {
        captureError = nil
        isListening = true
        onListeningChanged(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.otherMouseDown, .keyDown]) { event in
            if event.type == .keyDown {
                handleKey(event)
            } else if let captured = MouseButtonShortcut(buttonNumber: event.buttonNumber) {
                // Resume the global shortcuts *before* applying, so a registration failure
                // is reported as part of applying it.
                stopListening()
                captureError = onChange(captured)
            }
            return nil // swallow it so it doesn't also act on the Settings UI
        }
    }

    private func handleKey(_ event: NSEvent) {
        stopListening()
        guard UInt32(event.keyCode) != GlobalShortcut.escapeKeyCode else { return }
        // Some mice send a keystroke from their side buttons, which looks like typing.
        captureError = "That was a key, not a mouse button. If your mouse button sends a keyboard "
            + "shortcut, record it as the toggle shortcut above."
    }

    private func stopListening() {
        guard isListening else { return }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isListening = false
        onListeningChanged(false)
    }
}
