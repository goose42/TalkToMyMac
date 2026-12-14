import Foundation
import TalkToMyMacCore

/// A running `ttm-transcriber`: one model in its own process, so a crash in it can't take the app
/// down, and the Compare Models window can measure its memory and CPU apart from the app's.
@MainActor
final class TranscriberHelper {
    enum HelperError: LocalizedError {
        case missing(String)
        case stopped
        case model(String)

        var errorDescription: String? {
            switch self {
            case .missing(let name): return "The \(name) helper is missing from the app."
            case .stopped: return "The model stopped unexpectedly."
            case .model(let message): return message
            }
        }
    }

    /// What every model expects: 16 kHz mono.
    nonisolated static let sampleRate: Double = 16_000

    private let process = Process()
    private let input = Pipe()
    private var events: AsyncStream<TranscriberEvent>.Iterator

    var pid: pid_t { process.processIdentifier }

    init(for model: ComparisonModel) throws {
        guard let name = Self.name(for: model.runtime), let executable = Self.executable(named: name) else {
            throw HelperError.missing(Self.name(for: model.runtime) ?? "transcriber")
        }
        let output = Pipe()
        process.executableURL = executable
        process.standardInput = input
        process.standardOutput = output
        // Writing to a helper that has crashed must fail with an error, not a fatal SIGPIPE.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        let (stream, continuation) = AsyncStream<TranscriberEvent>.makeStream()
        events = stream.makeAsyncIterator()
        try process.run()
        Task.detached {
            // Ends when the helper exits, which ends the stream.
            do {
                for try await line in output.fileHandleForReading.bytes.lines {
                    if let event = try? TranscriberEvent(line: line) { continuation.yield(event) }
                }
            } catch {
                print("[TranscriberHelper] Reading failed: \(error)")
            }
            continuation.finish()
        }
    }

    func stop() {
        if process.isRunning { process.terminate() }
    }

    func download(_ model: ComparisonModel, to directory: URL, progress: @MainActor (Double) -> Void) async throws {
        try send(.download(modelID: model.id, directory: directory.path))
        while true {
            switch try await nextEvent() {
            case .downloadProgress(let fraction): progress(fraction)
            case .downloaded: return
            default: continue
            }
        }
    }

    /// Returns how long loading took, in seconds.
    func load(_ model: ComparisonModel, from directory: URL) async throws -> Double {
        try send(.load(modelID: model.id, directory: directory.path))
        while true {
            if case .loaded(let seconds) = try await nextEvent() { return seconds }
        }
    }

    /// Transcribes mono samples at `sampleRate`. Only one call may run at a time.
    func transcribe(id: String, samples: [Float], language: String?) async throws -> (text: String, seconds: Double) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("transcribe-\(UUID().uuidString).f32")
        defer { try? FileManager.default.removeItem(at: file) }
        try samples.withUnsafeBytes { try Data($0).write(to: file) }
        try send(.transcribe(id: id, samplesPath: file.path, language: language))
        while true {
            if case .transcribed(id, let text, let seconds) = try await nextEvent() { return (text, seconds) }
        }
    }

    private func send(_ request: TranscriberRequest) throws {
        do {
            try input.fileHandleForWriting.write(contentsOf: Data((request.line() + "\n").utf8))
        } catch {
            throw HelperError.stopped
        }
    }

    /// The next event, turning a reported failure, or the helper exiting, into an error.
    private func nextEvent() async throws -> TranscriberEvent {
        // Copied out and back because an isolated property can't be mutated across an await.
        var iterator = events
        let event = await withTaskCancellationHandler {
            await iterator.next(isolation: MainActor.shared)
        } onCancel: {
            Task { @MainActor in self.stop() }
        }
        events = iterator
        try Task.checkCancellation()
        guard let event else { throw HelperError.stopped }
        if case .failed(let message) = event { throw HelperError.model(message) }
        return event
    }

    /// Whether this build of the app includes what `model` runs on. The MLX helper is optional,
    /// because it needs Xcode's Metal toolchain to build.
    static func isAvailable(for model: ComparisonModel) -> Bool {
        name(for: model.runtime).map { executable(named: $0) != nil } ?? true
    }

    /// Nil for Apple's model, which doesn't use a helper.
    private static func name(for runtime: ComparisonModel.Runtime) -> String? {
        switch runtime {
        case .appleSpeech: return nil
        case .fluidAudio: return "ttm-transcriber"
        case .mlx: return "ttm-transcriber-mlx"
        }
    }

    /// In the app bundle's Helpers folder, or next to the executable when run with `swift run`.
    /// The MLX helper is inside a bundle of its own, which holds its GPU code.
    private static func executable(named name: String) -> URL? {
        guard let folder = Bundle.main.executableURL?.deletingLastPathComponent() else { return nil }
        let helpers = folder.deletingLastPathComponent().appendingPathComponent("Helpers")
        return [helpers, helpers.appendingPathComponent("\(name).app/Contents/MacOS"), folder]
            .map { $0.appendingPathComponent(name) }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
