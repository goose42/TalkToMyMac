import TalkToMyMacCore

/// The transcriber the recording pipeline sees: hands each recording to the engine
/// `settings.transcriptionEngine` selects once that engine's model is loaded, and to Apple's
/// on-device model otherwise. The setting is read on every call, so switching engines in
/// Settings takes effect on the next dictation.
/// `@unchecked Sendable`: holds only immutable references to thread-agnostic objects.
@available(macOS 26.0, *)
final class TranscriptionRouter: SpeechTranscribing, @unchecked Sendable {
    private let settings: FormattingSettings
    private let apple: SpeechTranscriptionService
    private let parakeet: ParakeetTranscriptionService
    private let hosted: HelperTranscriptionService

    init(settings: FormattingSettings, apple: SpeechTranscriptionService, parakeet: ParakeetTranscriptionService,
         hosted: HelperTranscriptionService) {
        self.settings = settings
        self.apple = apple
        self.parakeet = parakeet
        self.hosted = hosted
    }

    var isReady: Bool { apple.isReady || engine != .appleOnDevice }

    private var engine: TranscriptionEngine {
        let selected = settings.transcriptionEngine
        let state = selected == .parakeetTDTv3 ? parakeet.state
            : hosted.model == selected.model ? hosted.state : .notDownloaded
        return TranscriptionEngine.resolve(selected: selected, externalState: state)
    }

    func transcribe(samples: [Float], sampleRate: Double) async -> TranscriptionOutcome? {
        let engine = engine
        if let outcome = await transcribe(samples: samples, sampleRate: sampleRate, with: engine) {
            guard engine.mayHaveInvented(outcome.text), apple.isReady else { return outcome }
            // Without this, pressing the shortcut and saying nothing would paste "Thank you."
            return await apple.transcribe(samples: samples, sampleRate: sampleRate) == nil ? nil : outcome
        }
        // Don't lose the dictation: retry it with Apple's model.
        guard engine != .appleOnDevice, apple.isReady else { return nil }
        print("[TranscriptionRouter] \(engine.displayName) returned nothing; falling back to Apple's model")
        return await apple.transcribe(samples: samples, sampleRate: sampleRate)
    }

    private func transcribe(samples: [Float], sampleRate: Double, with engine: TranscriptionEngine) async -> TranscriptionOutcome? {
        switch engine {
        case .appleOnDevice:
            return await apple.transcribe(samples: samples, sampleRate: sampleRate)
        case .parakeetTDTv3:
            return await parakeet.transcribe(samples: samples, sampleRate: sampleRate, language: settings.parakeetLanguage)
        default:
            return await hosted.transcribe(samples: samples, sampleRate: sampleRate, language: settings.transcriptionLanguage)
                .map { TranscriptionOutcome(text: $0, engine: engine) }
        }
    }

    /// The candidates of whichever engine would transcribe a dictation right now, so words
    /// learned from a recording match what that engine actually writes.
    func transcribeAlternatives(samples: [Float], sampleRate: Double) async -> [String] {
        let engine = engine
        if engine == .appleOnDevice {
            return await apple.transcribeAlternatives(samples: samples, sampleRate: sampleRate)
        }
        // The external models offer just one.
        return await transcribe(samples: samples, sampleRate: sampleRate, with: engine).map { [$0.text] } ?? []
    }
}
