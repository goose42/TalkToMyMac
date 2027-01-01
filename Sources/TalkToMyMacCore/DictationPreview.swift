import CoreGraphics
import Foundation

public enum DictationPreviewMode: String, Sendable {
    case latestSentence
    case entireDictation

    public init(stored: String?) {
        self = stored.flatMap(Self.init(rawValue:)) ?? .latestSentence
    }

    public var expands: Bool { self == .entireDictation }

    public func text(from transcript: String) -> String {
        guard self == .latestSentence else { return transcript }
        var latest = transcript
        transcript.enumerateSubstrings(in: transcript.startIndex..<transcript.endIndex,
                                       options: [.bySentences, .reverse]) { sentence, _, _, stop in
            latest = sentence?.trimmingCharacters(in: .whitespacesAndNewlines) ?? transcript
            stop = true
        }
        return latest
    }
}

/// Give the first words two early passes, then revisit every two seconds. Keep completed text
/// and move forward without reprocessing an entire long dictation.
public struct DictationPreview: Sendable {
    private var onset: Int?
    private var start = 0
    private var lastCount = 0
    public private(set) var complete = false

    public init() {}

    public var hasSound: Bool { onset != nil }

    public mutating func noteSound(at index: Int, sampleRate: Double) {
        guard onset == nil else { return }
        onset = index
        // Preserve quiet consonants just before the meter crossed its floor.
        start = max(0, index - Int(0.15 * sampleRate))
    }

    public mutating func nextRange(count: Int, sampleRate: Double) -> Range<Int>? {
        guard let onset, sampleRate >= 1 else { return nil }
        let end = start + Int(6 * sampleRate)
        // Choose the next deadline from actual progress so a slow request skips missed passes.
        let deadline = [0.35, 0.9, 2.0].lazy
            .map { onset + Int(($0 * sampleRate).rounded(.up)) }
            .first { $0 > lastCount } ?? lastCount + Int(2 * sampleRate)
        guard count >= min(end, deadline) else { return nil }
        let range = start..<min(count, end)
        lastCount = range.upperBound
        complete = count >= end
        if complete { start = end }
        return range
    }
}

public struct PreviewTranscript {
    private var committed = ""
    private var partial = ""

    public init() {}

    public mutating func update(_ text: String, complete: Bool) -> String {
        if !text.isEmpty { partial = text }
        let preview = [committed, partial].filter { !$0.isEmpty }.joined(separator: " ")
        if complete {
            committed = preview
            partial = ""
        }
        return preview
    }
}

public struct DictationPreviewLayout {
    public static let compactSize = CGSize(width: 280, height: 68)
    public private(set) var size = compactSize

    public init() {}

    // Leave room for the waveform, spacing and vertical padding.
    public var textHeight: CGFloat { size.height - 34 }

    public mutating func fit(limit: CGSize, measure: (CGFloat) -> CGFloat) {
        let width = max(limit.width, Self.compactSize.width)
        let height = max(limit.height, Self.compactSize.height)
        size = CGSize(width: min(width, size.width), height: min(height, size.height))
        while measure(size.width - 24) > textHeight {
            let next = CGSize(width: min(width, (size.width * 1.2).rounded()),
                              height: min(height, (size.height * 1.2).rounded()))
            guard next != size else { break }
            size = next
        }
    }
}
