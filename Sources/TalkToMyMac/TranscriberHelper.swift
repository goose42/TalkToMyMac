import Foundation
import TalkToMyMacCore

/// A running `ttm-transcriber`: one model in its own process, so its memory and CPU can be
/// measured apart from the app's, and a crash in it can't interrupt dictation.
@MainActor
final class TranscriberHelper {
    enum HelperError: LocalizedError {
        case missing
        case stopped
        case model(String)

        var errorDescription: String? {
            switch self {
            case .missing: return "The ttm-transcriber helper is missing from the app. Rebuild it with “make build”."
            case .stopped: return "The model stopped unexpectedly."
            case .model(let message): return message
            }
        }
    }

    private let process = Process()
    private let input = Pipe()
    private var events: AsyncStream<TranscriberEvent>.Iterator

    var pid: pid_t { process.processIdentifier }

    init() throws {
        guard let executable = Self.executable else { throw HelperError.missing }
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

    func transcribe(id: String, samplesPath: String, language: String?) async throws -> (text: String, seconds: Double) {
        try send(.transcribe(id: id, samplesPath: samplesPath, language: language))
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

    /// In the app bundle's Helpers folder, or next to the executable when run with `swift run`.
    private static var executable: URL? {
        guard let folder = Bundle.main.executableURL?.deletingLastPathComponent() else { return nil }
        return [folder.deletingLastPathComponent().appendingPathComponent("Helpers"), folder]
            .map { $0.appendingPathComponent("ttm-transcriber") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
