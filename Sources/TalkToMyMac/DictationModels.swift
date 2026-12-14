import Foundation
import Observation
import TalkToMyMacCore

/// Puts the speech model chosen for dictation into use: loads it, frees the one before it, and
/// goes back to Apple's when it's turned off or deleted. Parakeet v3 runs inside the app and the
/// others in a helper; this hides the difference from the views.
@available(macOS 26.0, *)
@MainActor
@Observable
final class DictationModels {
    let library: ComparisonModelLibrary
    /// Whether a comparison is running, which may need any model's files.
    @ObservationIgnored var isComparing: () -> Bool = { false }

    private let settings: FormattingSettings
    private let parakeet: ParakeetTranscriptionService
    private let hosted: HelperTranscriptionService

    init(library: ComparisonModelLibrary, settings: FormattingSettings, parakeet: ParakeetTranscriptionService,
         hosted: HelperTranscriptionService) {
        self.library = library
        self.settings = settings
        self.parakeet = parakeet
        self.hosted = hosted
        library.onDownloaded = { [weak self] model in
            guard let self else { return }
            parakeet.refresh()
            if isSelected(model) { Task { await self.loadSelected() } }
        }
    }

    func isSelected(_ model: ComparisonModel) -> Bool { settings.transcriptionEngine.model == model }

    func state(of engine: TranscriptionEngine) -> ExternalModelState {
        switch library.state(of: engine.model) {
        case .unavailable:        return .failed("This build can't run the model.")
        case .downloading:        return .downloading
        case .notDownloaded:      return .notDownloaded
        case .failed(let reason): return .failed(reason)
        case .ready:
            if engine == .parakeetTDTv3 { return parakeet.state }
            return hosted.model == engine.model ? hosted.state : .downloaded
        }
    }

    /// Makes `engine` the dictation model. Apple's model fills in until it has loaded.
    func select(_ engine: TranscriptionEngine) {
        settings.transcriptionEngine = engine
        Task { await loadSelected() }
    }

    /// Loads the chosen model if it's on disk, and unloads any other.
    func loadSelected() async {
        let engine = settings.transcriptionEngine
        if engine != .parakeetTDTv3 { await parakeet.unload() }
        if hosted.model != engine.model { hosted.unload() }
        guard engine.isExternal, library.state(of: engine.model) == .ready else { return }
        if engine == .parakeetTDTv3 {
            await parakeet.load()
            // Another model may have been chosen while this one was loading.
            if settings.transcriptionEngine != .parakeetTDTv3 { await parakeet.unload() }
        } else if settings.transcriptionEngine == engine {
            await hosted.load(engine.model)
        }
    }

    func canDelete(_ model: ComparisonModel) -> Bool {
        guard ComparisonModelLibrary.isDeletable(model), !isComparing() else { return false }
        return TranscriptionEngine(modelID: model.id).map { state(of: $0) != .loading } ?? true
    }

    /// Deletes a model's files. If it's the dictation model, Apple's takes over.
    func delete(_ model: ComparisonModel) {
        guard canDelete(model) else { return }
        if isSelected(model) { settings.transcriptionEngine = .appleOnDevice }
        Task {
            await loadSelected()
            library.delete(model)
            parakeet.refresh()
        }
    }

    /// What deleting `model` leads to, for the confirmation.
    func deletionMessage(for model: ComparisonModel) -> String {
        let size = ComparisonModelLibrary.sizeOnDisk(model).formatted(.byteCount(style: .file))
        return "This frees \(size). " + (isSelected(model) ? "Dictation will use Apple's speech model. " : "")
            + "You can download the model again at any time."
    }
}
