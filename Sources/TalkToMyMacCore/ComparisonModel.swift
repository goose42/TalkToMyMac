/// A speech-to-text model the Compare Models window can run. Kept apart from
/// `TranscriptionEngine`, which lists the models dictation itself can use: comparing a model
/// doesn't make it selectable for dictation.
public struct ComparisonModel: Identifiable, Hashable, Sendable {
    /// What runs the model.
    public enum Runtime: Hashable, Sendable {
        /// macOS's own model, through the Speech framework.
        case appleSpeech
        /// A Core ML model, through FluidAudio in the `ttm-transcriber` helper.
        case fluidAudio
    }

    /// Stable identifier, saved with every comparison. A model dictation can also use has the
    /// same ID as its `TranscriptionEngine.modelID`.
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

    public static let all: [ComparisonModel] = [apple, parakeetV3, parakeetUltra, parakeetV2]

    public init?(id: String) {
        guard let model = Self.all.first(where: { $0.id == id }) else { return nil }
        self = model
    }

    /// What to compare `model` against until the user chooses: the likeliest upgrade.
    public static func defaultOpponent(for model: ComparisonModel) -> ComparisonModel {
        model == parakeetUltra ? parakeetV3 : parakeetUltra
    }

    private init(id: String, name: String, runtime: Runtime, folderName: String?, requiredFiles: [String],
                 downloadBytes: Int64?, languages: String) {
        self.id = id
        self.name = name
        self.runtime = runtime
        self.folderName = folderName
        self.requiredFiles = requiredFiles
        self.downloadBytes = downloadBytes
        self.languages = languages
    }

    private static func parakeet(id: String, name: String, folder: String, joint: String = "JointDecisionv3.mlmodelc",
                                 megabytes: Int64, languages: String) -> ComparisonModel {
        ComparisonModel(
            id: id, name: name, runtime: .fluidAudio, folderName: folder,
            requiredFiles: ["Preprocessor.mlmodelc", "Encoder.mlmodelc", "Decoder.mlmodelc", joint,
                            "parakeet_vocab.json"],
            downloadBytes: megabytes * 1_000_000, languages: languages)
    }
}
