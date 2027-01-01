/// Physical Fn plus one or more standard modifiers. After submission, wait
/// for the entire chord to clear so a trailing release cannot retrigger it.
public struct CommandChord {
    private let required: GlobalShortcut.Modifiers
    private var started: Double?
    private var waitingForRelease = false

    public init(modifiers: GlobalShortcut.Modifiers = .control) {
        required = modifiers.union(.function)
    }

    public mutating func update(_ flags: GlobalShortcut.Modifiers, at time: Double) -> ShortcutEvent? {
        if flags.intersection(required).isEmpty { waitingForRelease = false }
        if let started {
            guard !flags.isSuperset(of: required) else { return nil }
            self.started = nil
            waitingForRelease = !flags.intersection(required).isEmpty
            return time - started >= 0.3 ? .commandReleased : .commandInterrupted
        }
        guard flags == required, !waitingForRelease else { return nil }
        started = time
        return .commandPressed
    }

    public mutating func interrupt() -> ShortcutEvent? {
        guard started != nil else { return nil }
        started = nil
        waitingForRelease = true
        return .commandInterrupted
    }
}
