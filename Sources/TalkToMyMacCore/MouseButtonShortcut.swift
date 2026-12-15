/// A mouse button that starts and stops dictation, alongside the keyboard toggle shortcut.
public struct MouseButtonShortcut: Equatable, Sendable {
    /// The system's zero-based number: 0 is left, 1 right, 2 middle, 3 and up the side buttons.
    public let buttonNumber: Int

    /// Nil for the left and right buttons, since binding one would take it from every app.
    public init?(buttonNumber: Int) {
        guard buttonNumber >= 2 else { return nil }
        self.buttonNumber = buttonNumber
    }

    /// Counts from one, as mouse makers do, so the first side button is "Mouse Button 4".
    public var displayString: String {
        buttonNumber == 2 ? "Middle Button" : "Mouse Button \(buttonNumber + 1)"
    }
}

/// Decides what to do with each mouse button event while a button may be bound.
public struct MouseButtonPress: Sendable {
    public enum Action: Equatable, Sendable {
        /// Start or stop dictation, and keep the press from the focused app.
        case toggle
        case pass
    }

    public var shortcut: MouseButtonShortcut?
    /// Buttons whose press was consumed, so the matching release is consumed too.
    private var consumed: Set<Int> = []

    public init(shortcut: MouseButtonShortcut? = nil) {
        self.shortcut = shortcut
    }

    public mutating func buttonDown(_ number: Int) -> Action {
        guard let shortcut, shortcut.buttonNumber == number else {
            consumed.remove(number)
            return .pass
        }
        consumed.insert(number)
        return .toggle
    }

    /// Returns true if the release should be consumed.
    public mutating func buttonUp(_ number: Int) -> Bool {
        consumed.remove(number) != nil
    }

    /// Returns true if a drag should be consumed, because its press was.
    public func consumesDrag(_ number: Int) -> Bool {
        consumed.contains(number)
    }
}
