import FluidAudio
import Foundation
import TalkToMyMacCore

/// Runs one of the Parakeet models, configured just as `ParakeetTranscriptionService` does for
/// dictation.
struct ParakeetModel {
    struct UnknownModel: LocalizedError {
        let id: String
        var errorDescription: String? { "This version can't run the model “\(id)”." }
    }

    private let manager: AsrManager

    static func download(modelID: String, to directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        _ = try await AsrModels.download(to: directory, version: try version(of: modelID)) {
            progress($0.fractionCompleted)
        }
    }

    /// `loadLocal` rather than `load`, which would download anything that's missing.
    static func load(modelID: String, from directory: URL) async throws -> ParakeetModel {
        let models = try AsrModels.loadLocal(from: directory, version: try version(of: modelID))
        let manager = AsrManager(config: .default)
        try await manager.loadModels(models)
        return ParakeetModel(manager: manager)
    }

    func transcribe(_ samples: [Float], language: String?) async throws -> String {
        var state = TdtDecoderState.make()
        let hint = language.flatMap(Language.init(rawValue:))
        let result = try await manager.transcribe(samples, decoderState: &state, language: hint)
        return result.text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func version(of modelID: String) throws -> AsrModelVersion {
        switch modelID {
        case ComparisonModel.parakeetV3.id:    return .v3
        case ComparisonModel.parakeetUltra.id: return .ultra
        case ComparisonModel.parakeetV2.id:    return .v2
        default: throw UnknownModel(id: modelID)
        }
    }
}
