/// A speech-to-text model the app can run, for dictation or in the Compare Models window. Each
/// has a `TranscriptionEngine`, which is what the settings and history refer to.
public struct ComparisonModel: Identifiable, Hashable, Sendable {
    /// What runs the model.
    public enum Runtime: Hashable, Sendable {
        /// macOS's own model, through the Speech framework.
        case appleSpeech
        /// A Core ML model, through FluidAudio in the `ttm-transcriber` helper.
        case fluidAudio
        /// An MLX model on the GPU, in the `ttm-transcriber-mlx` helper, which needs Xcode to build.
        case mlx
    }

    /// Where a model's files come from on Hugging Face.
    public struct Source: Hashable, Sendable {
        public let repo: String
        /// A commit, so every download of a model is the same.
        public let revision: String
    }

    /// Stable identifier, saved with every comparison and dictation. The same as its
    /// `TranscriptionEngine.modelID`.
    public let id: String
    public let name: String
    public let runtime: Runtime
    /// Folder its files live in, inside the app's Models folder; nil if macOS manages them.
    public let folderName: String?
    /// Files that must be in that folder for the model to load.
    public let requiredFiles: [String]
    /// Approximate size of the download.
    public let downloadBytes: Int64?
    public let languages: String
    /// Where to download it from; nil if FluidAudio or macOS decides.
    public let source: Source?
    /// Whether it must be told the language, because it can't detect it.
    public let needsLanguage: Bool
    /// Roughly the most memory it uses, measured on recordings of up to two minutes; nil if it's
    /// too little to matter.
    public let memoryBytes: Int64?

    /// Whether the model would take over half of a Mac's memory, and so could slow everything down.
    public func isHeavy(forMemory physicalBytes: Int64) -> Bool {
        memoryBytes.map { $0 > physicalBytes / 2 } ?? false
    }

    public var isEnglishOnly: Bool { self == .parakeetV2 || self == .parakeetRNNT }

    /// Something to know before dictating with it, if anything.
    public var caveat: String? {
        self == .parakeetRNNT ? "Writes no capitals or punctuation." : nil
    }

    public static let apple = ComparisonModel(
        id: TranscriptionEngine.appleOnDevice.modelID, name: TranscriptionEngine.appleOnDevice.displayName,
        runtime: .appleSpeech, folderName: nil, requiredFiles: [], downloadBytes: nil,
        languages: "Built into macOS")

    public static let parakeetV3 = parakeet(
        id: TranscriptionEngine.parakeetTDTv3.modelID, name: TranscriptionEngine.parakeetTDTv3.displayName,
        folder: "parakeet-tdt-0.6b-v3", megabytes: 480, languages: "25 European languages")

    public static let parakeetUltra = parakeet(
        id: "parakeet-ultra", name: "Parakeet Ultra",
        folder: "parakeet-ultra", megabytes: 630, languages: "25 European languages")

    public static let parakeetV2 = parakeet(
        id: "parakeet-tdt-0.6b-v2", name: "Parakeet TDT 0.6B v2",
        folder: "parakeet-tdt-0.6b-v2", joint: "JointDecision.mlmodelc", megabytes: 465, languages: "English only")

    public static let whisperLargeV2 = whisper(
        id: "whisper-large-v2", name: "Whisper Large v2", repo: "mlx-community/whisper-large-v2-asr-fp16",
        revision: "e3349bbf90c4aefba4ba02e20d5e07d00ca2dead", megabytes: 3_090, memoryMegabytes: 4_100)

    public static let whisperLargeV3 = whisper(
        id: "whisper-large-v3", name: "Whisper Large v3", repo: "mlx-community/whisper-large-v3-asr-fp16",
        revision: "f4b9d561e7f1a5c0587726ff7ff03da2cc80fcf9", megabytes: 3_090, memoryMegabytes: 4_100)

    public static let whisperLargeV3Turbo = whisper(
        id: "whisper-large-v3-turbo", name: "Whisper Large v3 Turbo", repo: "mlx-community/whisper-large-v3-turbo-asr-fp16",
        revision: "624c19c9af5603fa73b83bce14d4aeea96156d18", megabytes: 1_620, memoryMegabytes: 2_500)

    public static let qwen3ASR = mlx(
        id: "qwen3-asr-1.7b", name: "Qwen3-ASR 1.7B", repo: "mlx-community/Qwen3-ASR-1.7B-bf16",
        revision: "e1f6c266914abc5a46e8756e02580f834a6cf8a7",
        files: ["chat_template.json", "generation_config.json", "merges.txt", "preprocessor_config.json",
                "tokenizer_config.json", "vocab.json"],
        megabytes: 4_080, memoryMegabytes: 5_300, languages: "30 languages")

    public static let cohereTranscribe = mlx(
        id: "cohere-transcribe-03-2026", name: "Cohere Transcribe", repo: "beshkenadze/cohere-transcribe-03-2026-mlx-fp16",
        revision: "06bbe0d853a93cbbf7c1f40cffccd4c5481459ef",
        files: ["preprocessor_config.json", "special_tokens_map.json", "tokenizer.model", "tokenizer_config.json"],
        megabytes: 4_130, memoryMegabytes: 5_000, languages: "14 languages", needsLanguage: true)

    public static let cohereTranscribe2 = cohere2(
        id: "cohere-transcribe-2.0", name: "Cohere Transcribe 2.0", repo: "CohereLabs/cohere-transcribe-2.0",
        revision: "9a3e4a35285e4d7a390bd632bc6a90c871fc7531", megabytes: 4_300, memoryMegabytes: 5_000)

    public static let cohereTranscribe2Nano = cohere2(
        id: "cohere-transcribe-2.0-nano", name: "Cohere Transcribe 2.0 Nano",
        repo: "CohereLabs/cohere-transcribe-2.0-nano",
        revision: "6ae4cfe3a74eb329fc34d991e52fc027d0210ff7", megabytes: 920, memoryMegabytes: 1_500)

    /// A fine-tune of Whisper Large v3 Turbo.
    public static let theWhisperTurbo = whisper(
        id: "thewhisper-large-v3-turbo", name: "TheWhisper Large v3 Turbo", repo: "TheStageAI/thewhisper-large-v3-turbo",
        revision: "6990767a4b1c15bd7d3a77ba6953236bc8acdb1d", megabytes: 3_240, memoryMegabytes: 4_800)

    /// A fine-tune of Qwen3-ASR 1.7B.
    public static let musciASR = mlx(
        id: "musci-asr-qwen-1019", name: "Musci-ASR 1.7B", repo: "Musci-research/Musci-ASR-qwen-1019",
        revision: "c376e9c4faa9e01a6b54752080448f617847ffe1", weights: "model-00000-of-00001.safetensors",
        files: ["chat_template.json", "generation_config.json", "merges.txt", "preprocessor_config.json",
                "tokenizer.json", "tokenizer_config.json", "vocab.json"],
        megabytes: 4_090, memoryMegabytes: 5_800, languages: "30 languages")

    public static let parakeetRNNT = mlx(
        id: "parakeet-rnnt-1.1b", name: "Parakeet RNNT 1.1B", repo: "mlx-community/parakeet-rnnt-1.1b",
        revision: "7f399a0d3442123deae9194e71f5c984b2879efa", files: ["tokenizer.model", "vocab.txt"],
        megabytes: 4_280, memoryMegabytes: 4_200, languages: "English only")

    public static let graniteSpeech = mlx(
        id: "granite-speech-5.0-2b", name: "Granite Speech 5.0 2B", repo: "ibm-granite/granite-speech-5.0-2b",
        revision: "cf467f6cc2698739019113bc71739c4663b81d80",
        files: ["added_tokens.json", "chat_template.jinja", "generation_config.json", "merges.txt",
                "preprocessor_config.json", "processor_config.json", "special_tokens_map.json", "tokenizer.json",
                "tokenizer_config.json", "vocab.json"],
        megabytes: 4_640, memoryMegabytes: 14_200, languages: "6 languages")

    public static let all: [ComparisonModel] = [
        apple, parakeetV3, parakeetUltra, parakeetV2, parakeetRNNT,
        cohereTranscribe2, cohereTranscribe2Nano, cohereTranscribe, theWhisperTurbo,
        whisperLargeV3Turbo, whisperLargeV3, whisperLargeV2, musciASR, qwen3ASR, graniteSpeech,
    ]

    public init?(id: String) {
        guard let model = Self.all.first(where: { $0.id == id }) else { return nil }
        self = model
    }

    /// What to compare `model` against until the user chooses: the likeliest upgrade.
    public static func defaultOpponent(for model: ComparisonModel) -> ComparisonModel {
        model == parakeetUltra ? parakeetV3 : parakeetUltra
    }

    private init(id: String, name: String, runtime: Runtime, folderName: String?, requiredFiles: [String],
                 downloadBytes: Int64?, languages: String, source: Source? = nil, needsLanguage: Bool = false,
                 memoryBytes: Int64? = nil) {
        self.id = id
        self.name = name
        self.runtime = runtime
        self.folderName = folderName
        self.requiredFiles = requiredFiles
        self.downloadBytes = downloadBytes
        self.languages = languages
        self.source = source
        self.needsLanguage = needsLanguage
        self.memoryBytes = memoryBytes
    }

    private static func parakeet(id: String, name: String, folder: String, joint: String = "JointDecisionv3.mlmodelc",
                                 megabytes: Int64, languages: String) -> ComparisonModel {
        ComparisonModel(
            id: id, name: name, runtime: .fluidAudio, folderName: folder,
            requiredFiles: ["Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc", joint,
                            "parakeet_vocab.json"],
            downloadBytes: megabytes * 1_000_000, languages: languages)
    }

    private static func mlx(id: String, name: String, repo: String, revision: String,
                            weights: String = "model.safetensors", files: [String],
                            megabytes: Int64, memoryMegabytes: Int64, languages: String,
                            needsLanguage: Bool = false) -> ComparisonModel {
        ComparisonModel(
            id: id, name: name, runtime: .mlx, folderName: id,
            requiredFiles: ["config.json", weights] + files,
            downloadBytes: megabytes * 1_000_000, languages: languages,
            source: Source(repo: repo, revision: revision), needsLanguage: needsLanguage,
            memoryBytes: memoryMegabytes * 1_000_000)
    }

    private static func cohere2(id: String, name: String, repo: String, revision: String,
                                megabytes: Int64, memoryMegabytes: Int64) -> ComparisonModel {
        mlx(id: id, name: name, repo: repo, revision: revision,
            files: ["chat_template.jinja", "generation_config.json", "processor_config.json",
                    "special_tokens_map.json", "tokenizer.json", "tokenizer_config.json"],
            megabytes: megabytes, memoryMegabytes: memoryMegabytes, languages: "14 languages")
    }

    private static func whisper(id: String, name: String, repo: String, revision: String,
                                megabytes: Int64, memoryMegabytes: Int64) -> ComparisonModel {
        mlx(id: id, name: name, repo: repo, revision: revision,
            files: ["added_tokens.json", "generation_config.json", "merges.txt", "normalizer.json",
                    "preprocessor_config.json", "special_tokens_map.json", "tokenizer.json",
                    "tokenizer_config.json", "vocab.json"],
            megabytes: megabytes, memoryMegabytes: memoryMegabytes, languages: "About 100 languages")
    }
}
