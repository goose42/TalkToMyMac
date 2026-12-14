import Dispatch
import Foundation
import TalkToMyMacCore

/// A speech model a helper can run.
public protocol TranscriberModel {
    static func download(modelID: String, to directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws
    /// Must never download anything.
    static func load(modelID: String, from directory: URL) async throws -> Self
    /// Transcribes 16 kHz mono samples. A nil language lets the model detect it.
    func transcribe(_ samples: [Float], language: String?) async throws -> String
}

public struct UnknownModel: LocalizedError {
    let id: String
    public init(id: String) { self.id = id }
    public var errorDescription: String? { "This version can't run the model “\(id)”." }
}

/// What every `ttm-transcriber` helper does: downloads or runs one speech model for
/// dictation or the Compare Models window. Reads `TranscriberRequest`s from standard input, one per line, and answers with
/// `TranscriberEvent`s on standard output. Returns when its input closes, and exits if the app
/// that started it goes away.
public enum TranscriberLoop {
    public static func run<Model: TranscriberModel>(_: Model.Type) async {
        // Libraries may print to standard output, which would corrupt the messages. Keep the
        // real one for messages and send everything else to standard error.
        let messages = FileHandle(fileDescriptor: dup(STDOUT_FILENO), closeOnDealloc: true)
        dup2(STDERR_FILENO, STDOUT_FILENO)

        let parentWatch = DispatchSource.makeProcessSource(identifier: getppid(), eventMask: .exit, queue: .global())
        parentWatch.setEventHandler { exit(0) }
        parentWatch.resume()

        @Sendable func send(_ event: TranscriberEvent) {
            guard let line = try? event.line() else { return }
            try? messages.write(contentsOf: Data((line + "\n").utf8))
        }

        var model: Model?
        while let line = readLine() {
            do {
                switch try TranscriberRequest(line: line) {
                case .download(let modelID, let directory):
                    try await Model.download(modelID: modelID, to: URL(fileURLWithPath: directory)) {
                        send(.downloadProgress($0))
                    }
                    send(.downloaded)

                case .load(let modelID, let directory):
                    let start = ContinuousClock.now
                    let loaded = try await Model.load(modelID: modelID, from: URL(fileURLWithPath: directory))
                    let took = seconds(since: start)
                    // The first run is always slow, so get it out of the way on a second of silence.
                    _ = try? await loaded.transcribe([Float](repeating: 0, count: 16_000), language: "en")
                    model = loaded
                    send(.loaded(seconds: took))

                case .transcribe(let id, let samplesPath, let language):
                    guard let model else { throw NotLoaded() }
                    let samples = try readSamples(samplesPath)
                    let start = ContinuousClock.now
                    let text = try await model.transcribe(samples, language: language)
                    send(.transcribed(id: id, text: text, seconds: seconds(since: start)))
                }
            } catch {
                send(.failed(message: error.localizedDescription))
            }
        }
        parentWatch.cancel()
    }

    private struct NotLoaded: LocalizedError {
        var errorDescription: String? { "No model is loaded." }
    }

    private static func seconds(since start: ContinuousClock.Instant) -> Double {
        (ContinuousClock.now - start) / .seconds(1)
    }

    private static func readSamples(_ path: String) throws -> [Float] {
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        return [Float](unsafeUninitializedCapacity: data.count / MemoryLayout<Float>.stride) { buffer, count in
            count = data.copyBytes(to: buffer) / MemoryLayout<Float>.stride
        }
    }
}
