/// Holds back the relaunch that finishes an update until no dictation would be lost.
///
/// Recording isn't the whole of a dictation: the recorder is idle again while the text is still
/// being transcribed, formatted and pasted, so that's counted separately.
public struct UpdateRelaunchGate: Equatable, Sendable {
    private var isRecording = false
    private var processing = 0
    private var isPostponed = false

    public init() {}

    public var canRelaunch: Bool { !isRecording && processing == 0 }

    public mutating func setRecording(_ recording: Bool) { isRecording = recording }

    public mutating func beginProcessing() { processing += 1 }

    public mutating func endProcessing() { processing = max(0, processing - 1) }

    /// Call when an update wants to relaunch. True means it has to wait for `takePostponedRelaunch()`.
    public mutating func postponeIfBusy() -> Bool {
        isPostponed = !canRelaunch
        return isPostponed
    }

    /// True once, when a postponed relaunch can go ahead.
    public mutating func takePostponedRelaunch() -> Bool {
        guard isPostponed, canRelaunch else { return false }
        isPostponed = false
        return true
    }
}
