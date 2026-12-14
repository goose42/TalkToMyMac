import Foundation

/// Which speech-to-text model transcribes dictations. One for each `ComparisonModel`, in the
/// same order. Raw values are saved in the settings, so they must never change.
public enum TranscriptionEngine: String, CaseIterable, Hashable, Sendable {
    /// Apple's `SpeechAnalyzer`, managed by macOS. Always available as the fallback.
    case appleOnDevice
    /// NVIDIA Parakeet TDT 0.6B v3 as a Core ML model, run inside the app through FluidAudio.
    case parakeetTDTv3
    // The rest run in a helper process.
    case parakeetUltra = "parakeet-ultra"
    case parakeetTDTv2 = "parakeet-tdt-0.6b-v2"
    case parakeetRNNT = "parakeet-rnnt-1.1b"
    case cohereTranscribe2 = "cohere-transcribe-2.0"
    case cohereTranscribe2Nano = "cohere-transcribe-2.0-nano"
    case cohereTranscribe = "cohere-transcribe-03-2026"
    case theWhisperTurbo = "thewhisper-large-v3-turbo"
    case whisperLargeV3Turbo = "whisper-large-v3-turbo"
    case whisperLargeV3 = "whisper-large-v3"
    case whisperLargeV2 = "whisper-large-v2"
    case musciASR = "musci-asr-qwen-1019"
    case qwen3ASR = "qwen3-asr-1.7b"
    case graniteSpeech = "granite-speech-5.0-2b"

    /// The engine selected on first launch.
    public static let `default`: TranscriptionEngine = .appleOnDevice

    /// Looks an engine up by its `modelID`, e.g. when reading the metrics table.
    public init?(modelID: String) {
        guard let engine = Self.allCases.first(where: { $0.modelID == modelID }) else { return nil }
        self = engine
    }

    /// Stable identifier recorded with each dictation.
    public var modelID: String {
        switch self {
        case .appleOnDevice: return "apple-on-device"
        case .parakeetTDTv3: return "parakeet-tdt-0.6b-v3"
        default: return rawValue
        }
    }

    public var displayName: String {
        switch self {
        case .appleOnDevice: return "Apple Speech (on-device)"
        case .parakeetTDTv3: return "Parakeet TDT 0.6B v3"
        default: return model.name
        }
    }

    /// The model's details: where its files live, its size and what it supports.
    public var model: ComparisonModel {
        guard let model = ComparisonModel(id: modelID) else { preconditionFailure("No model for \(self)") }
        return model
    }

    /// Whether the app downloads and hosts this model itself, rather than macOS.
    public var isExternal: Bool { self != .appleOnDevice }

    /// The language to tell the model to expect, as an ISO code, or nil to let it detect one.
    /// `system` is the Mac's language, for models that can't detect any.
    public func language(chosen: ParakeetLanguage?, system: String?) -> String? {
        if self == .appleOnDevice { return nil }
        if model.isEnglishOnly { return "en" }
        return chosen?.rawValue ?? (model.needsLanguage ? system ?? "en" : nil)
    }

    /// Whether `text` is short enough to be words the model made up for a recording with no speech
    /// in it, as Whisper and Cohere do ("Thank you."). Worth checking with another model.
    public func mayHaveInvented(_ text: String) -> Bool {
        model.runtime == .mlx && WordDiff.wordCount(text) <= 5
    }

    /// The engine that should actually transcribe: the selected one once its model is loaded,
    /// otherwise Apple's — so dictation keeps working while a model downloads or loads, and
    /// unloading a model drops straight back to Apple's.
    public static func resolve(selected: TranscriptionEngine, externalState: ExternalModelState) -> TranscriptionEngine {
        guard selected.isExternal, externalState == .ready else { return .appleOnDevice }
        return selected
    }
}

/// Lifecycle of a model the app downloads and hosts itself.
public enum ExternalModelState: Equatable, Sendable {
    case notDownloaded
    case downloading
    /// On disk, but not loaded into memory.
    case downloaded
    case loading
    /// Loaded and able to transcribe.
    case ready
    case failed(String)

    /// Whether the model's files are on disk.
    public var isOnDisk: Bool {
        switch self {
        case .downloaded, .loading, .ready:          return true
        case .notDownloaded, .downloading, .failed:  return false
        }
    }
}

/// What one transcription produced, and which engine produced it.
public struct TranscriptionOutcome: Equatable, Sendable {
    public let text: String
    public let engine: TranscriptionEngine

    public init(text: String, engine: TranscriptionEngine) {
        self.text = text
        self.engine = engine
    }
}

/// The time limit on a transcription in a helper process. Past it, Apple's model takes over.
public enum TranscriptionDeadline {
    public static func timeout(audioSeconds: Double) -> Duration { .seconds(10 + audioSeconds / 2) }
}
