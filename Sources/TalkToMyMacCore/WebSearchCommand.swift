import Foundation

public struct CommandResult: Sendable {
    public let question: String
    public let answer: String?
    public let sources: [SearchSource]
    public let provider: FormattingProvider
    public let notice: String?
}

public enum CommandState: Sendable {
    case listening, transcribing, searching, summarizing, finished(CommandResult), failed(String)
}

public protocol AnswerGenerating: Sendable {
    var provider: FormattingProvider { get }
    func answer(input: String) async throws -> String
}

public protocol VoiceCommand: Sendable {
    func matches(_ question: String) -> Bool
    func run(_ question: String, progress: @MainActor @Sendable (CommandState) -> Void) async throws -> CommandResult
}

public struct CommandRouter: Sendable {
    private let defaultCommand: any VoiceCommand
    private let commands: [any VoiceCommand]

    public init(defaultCommand: any VoiceCommand, commands: [any VoiceCommand] = []) {
        self.defaultCommand = defaultCommand
        self.commands = commands
    }

    public func route(_ question: String) -> any VoiceCommand {
        commands.first { $0.matches(question) } ?? defaultCommand
    }
}

public struct WebSearchCommand: VoiceCommand {
    let search: any WebSearchProvider
    let generator: any AnswerGenerating

    public init(search: any WebSearchProvider, generator: any AnswerGenerating) {
        self.search = search
        self.generator = generator
    }

    public static let temperature = 0.2
    public static let maximumResponseTokens = 512

    public static func input(question: String, sources: [SearchSource], remote: Bool, date: Date = Date()) -> String {
        let day = date.formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
        let limit = (remote ? 16000 : 3600) / max(1, sources.count)
        let evidence = sources.enumerated().map { index, source in
            "[\(index + 1)] \(source.title.prefix(120))\n\(source.snippet.prefix(limit))"
        }.joined(separator: "\n\n")
        return "Date: \(day)\nQuestion: \(question.prefix(1000))\nEvidence:\n\(evidence)"
    }

    public func matches(_ question: String) -> Bool { true }

    public func run(_ question: String, progress: @MainActor @Sendable (CommandState) -> Void) async throws -> CommandResult {
        try Task.checkCancellation()
        await progress(.searching)
        let sources = try await search.search(question)
        try Task.checkCancellation()
        guard !sources.isEmpty else { throw SearchError.empty }
        await progress(.summarizing)
        let provider = generator.provider
        let input = Self.input(question: question, sources: sources, remote: provider != .appleOnDevice)
        let output = await withDeadline(.seconds(30)) {
            (try? await generator.answer(input: input))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        }
        try Task.checkCancellation()
        let answer = output.flatMap { text -> String? in
            guard !text.isEmpty else { return nil }
            for match in text.matches(of: /\[(\d+)\]/) {
                guard let id = Int(match.1), (1...sources.count).contains(id) else { return nil }
            }
            return text
        }
        let failure = provider == .appleOnDevice
            ? "Check Apple Intelligence availability or choose another model in Settings → Commands."
            : "Check your \(provider.displayName) key in Settings → Models or choose another model."
        return CommandResult(question: question, answer: answer, sources: sources, provider: provider,
                             notice: answer == nil ? "Couldn’t summarize these results. " + failure : nil)
    }
}
