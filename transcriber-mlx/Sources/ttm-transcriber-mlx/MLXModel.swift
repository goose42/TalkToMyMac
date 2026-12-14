import Foundation
import HuggingFace
import MLX
import MLXAudioSTT
import TalkToMyMacCore
import TranscriberLoop

/// Runs one of the models that use the GPU through MLX.
struct MLXModel: TranscriberModel {
    private let model: any STTGenerationModel

    /// Straight into `directory`, without Hugging Face's shared cache, so deleting the folder
    /// deletes the model. Sends no token: the models are public.
    static func download(modelID: String, to directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        guard let model = ComparisonModel(id: modelID), let source = model.source,
              let repo = Repo.ID(rawValue: source.repo) else { throw UnknownModel(id: modelID) }
        let client = HubClient(host: HubClient.defaultHost, bearerToken: nil, cache: nil)
        _ = try await client.downloadSnapshot(
            of: repo, to: directory, revision: source.revision, matching: model.requiredFiles,
            progressHandler: { progress($0.fractionCompleted) })
    }

    static func load(modelID: String, from directory: URL) async throws -> MLXModel {
        // Checked here because some loaders download whatever is missing.
        guard let model = ComparisonModel(id: modelID), model.runtime == .mlx else { throw UnknownModel(id: modelID) }
        for file in model.requiredFiles where !FileManager.default.fileExists(atPath: directory.appendingPathComponent(file).path) {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: file])
        }
        // MLX otherwise holds on to freed GPU memory without limit, up to several times the model's
        // size, which would be reported as the model's own and could starve a smaller Mac.
        Memory.cacheLimit = 256 << 20
        return MLXModel(model: try await STT.loadModel(modelRepo: directory.path))
    }

    func transcribe(_ samples: [Float], language: String?) async throws -> String {
        let audio = MLXArray(samples)
        let output: STTOutput
        if let granite = model as? GraniteSpeechModel {
            // Its `language` parameter asks for a translation, and it only punctuates if told to.
            output = granite.generate(audio: audio, sourceLanguage: language, punctuate: true)
        } else {
            let defaults = model.defaultGenerationParameters
            // The second Cohere model crashes on a language it doesn't know, so let it detect those.
            let isUnknown = model is CohereTranscribe2Model
                && !CohereTranscribe2Model.languages.contains(language ?? "")
            // Cohere's model hears at most 35 seconds (`max_audio_clip_s` in its config) and drops
            // the rest, but the library gives it 20 minutes at a time unless told otherwise.
            let chunkDuration = model is CohereTranscribeModel ? 35 : defaults.chunkDuration
            output = model.generate(audio: audio, generationParameters: STTGenerateParameters(
                maxTokens: defaults.maxTokens, temperature: 0, language: isUnknown ? nil : language,
                chunkDuration: chunkDuration, minChunkDuration: defaults.minChunkDuration))
        }
        // Some models put each chunk of a long recording on its own line.
        return output.text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
