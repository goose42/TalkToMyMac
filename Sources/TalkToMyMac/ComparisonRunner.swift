import AVFoundation
import Foundation
import Observation
import TalkToMyMacCore

/// Runs a comparison: model A over every recording, then model B over the same ones, saving as
/// it goes so a comparison that's stopped can be resumed. The models never run together, so
/// neither slows the other down.
@MainActor
@Observable
final class ComparisonRunner {
    struct Progress: Equatable {
        let runID: String
        var modelID: String
        var step: Step
        /// Clips transcribed so far, counting both models.
        var completed: Int
        let total: Int
    }

    enum Step: Equatable {
        case loading, transcribing, waitingForDictation
    }

    /// Nil when nothing is running.
    private(set) var progress: Progress?
    /// Why a comparison stopped early, by run ID.
    private(set) var failures: [String: String] = [:]

    private let store: ComparisonStore
    private let speechService: SpeechTranscriptionService
    /// Whether the user is dictating, which comes first.
    private let isDictating: @MainActor () -> Bool
    @ObservationIgnored private var task: Task<Void, Never>?

    init(store: ComparisonStore, speechService: SpeechTranscriptionService, isDictating: @escaping @MainActor () -> Bool) {
        self.store = store
        self.speechService = speechService
        self.isDictating = isDictating
    }

    /// Starts `run`, or carries on from where it stopped.
    func start(_ run: ComparisonRun) {
        guard task == nil else { return }
        failures[run.id] = nil
        let recordings = store.recordings(run: run.id)
        let models = [run.modelA, run.modelB]
        let completed = models.map { store.outputs(run: run.id, model: $0).count }.reduce(0, +)
        progress = Progress(runID: run.id, modelID: run.modelA, step: .loading, completed: completed,
                            total: recordings.count * models.count)
        task = Task {
            do {
                for model in models {
                    try await transcribe(recordings, with: model, in: run)
                }
            } catch {
                if !Task.isCancelled { failures[run.id] = error.localizedDescription }
            }
            progress = nil
            task = nil
        }
    }

    /// Stops after discarding the clip in progress.
    func cancel() { task?.cancel() }

    private func transcribe(_ recordings: [ComparisonRecording], with modelID: String, in run: ComparisonRun) async throws {
        let done = store.outputs(run: run.id, model: modelID)
        let pending = recordings.filter { done[$0.id] == nil }
        guard !pending.isEmpty else { return }

        progress?.modelID = modelID
        progress?.step = .loading
        let transcriber = try await makeTranscriber(modelID, language: run.language)
        defer { transcriber.stop() }
        var usage = store.usage(run: run.id, model: modelID) ?? ResourceUsage()
        usage.loadSeconds = transcriber.loadSeconds

        for recording in pending {
            while isDictating() {
                progress?.step = .waitingForDictation
                try await Task.sleep(for: .milliseconds(250))
            }
            try Task.checkCancellation()
            progress?.step = .transcribing

            var fatal: Error?
            let output: ComparisonOutput
            do {
                output = try await Self.measure(transcriber, recording, language: run.language, usage: &usage)
            } catch {
                try Task.checkCancellation()
                output = ComparisonOutput(text: "", seconds: 0, error: error.localizedDescription)
                // The clip is recorded as failed, so resuming moves past it.
                if case TranscriberHelper.HelperError.stopped = error { fatal = error }
            }
            store.save(output, of: recording.id, model: modelID, run: run.id)
            store.save(usage, model: modelID, run: run.id)
            progress?.completed += 1
            if let fatal { throw fatal }
        }
    }

    private static func measure(_ transcriber: any ComparisonTranscribing, _ recording: ComparisonRecording,
                                language: String?, usage: inout ResourceUsage) async throws -> ComparisonOutput {
        guard let url = AudioCapture.recordingURL(id: recording.id) else { throw ComparisonError.recordingMissing }
        let samples = try await Task.detached { try RecordingDecoder.samples(of: url) }.value

        // Memory peaks mid-clip, so poll it while the model works.
        let poll = Task { @MainActor in
            var readings: [ResourceSnapshot] = []
            while !Task.isCancelled {
                readings.append(ProcessResources.memorySnapshot(of: transcriber.pids))
                try? await Task.sleep(for: .milliseconds(200))
            }
            return readings
        }
        defer { poll.cancel() }

        let before = ProcessResources.snapshot(of: transcriber.pids)
        let (text, seconds) = try await transcriber.transcribe(id: recording.id, samples: samples, language: language)
        let after = ProcessResources.snapshot(of: transcriber.pids)
        poll.cancel()
        usage.add(from: before, to: after)
        for reading in await poll.value { usage.observe(reading) }
        return ComparisonOutput(text: text, seconds: seconds, error: nil)
    }

    private func makeTranscriber(_ modelID: String, language: String?) async throws -> any ComparisonTranscribing {
        guard let model = ComparisonModel(id: modelID) else { throw ComparisonError.unknownModel }
        switch model.runtime {
        case .appleSpeech:
            return try await AppleComparisonTranscriber(dictationService: speechService, language: language)
        case .fluidAudio, .mlx:
            return try await HelperComparisonTranscriber(model: model)
        }
    }
}

enum ComparisonError: LocalizedError {
    case recordingMissing, unknownModel, appleSpeechUnavailable(String?)

    var errorDescription: String? {
        switch self {
        case .recordingMissing: return "The recording is no longer on disk."
        case .unknownModel: return "This version of the app can't run the model."
        case .appleSpeechUnavailable(let reason): return reason ?? "Apple's speech model isn't ready."
        }
    }
}

// MARK: - Transcribers

/// A loaded model, given 16 kHz mono samples.
@MainActor
private protocol ComparisonTranscribing {
    /// The processes doing the work.
    var pids: [pid_t] { get }
    var loadSeconds: Double? { get }
    func transcribe(id: String, samples: [Float], language: String?) async throws -> (text: String, seconds: Double)
    func stop()
}

private struct HelperComparisonTranscriber: ComparisonTranscribing {
    let loadSeconds: Double?
    private let helper: TranscriberHelper

    init(model: ComparisonModel) async throws {
        guard let directory = ComparisonModelLibrary.directory(of: model) else { throw ComparisonError.unknownModel }
        helper = try TranscriberHelper(for: model)
        do {
            loadSeconds = try await helper.load(model, from: directory)
        } catch {
            helper.stop()
            throw error
        }
    }

    var pids: [pid_t] { [helper.pid] }

    func transcribe(id: String, samples: [Float], language: String?) async throws -> (text: String, seconds: Double) {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("comparison-\(UUID().uuidString).f32")
        defer { try? FileManager.default.removeItem(at: file) }
        try samples.withUnsafeBytes { try Data($0).write(to: file) }
        return try await helper.transcribe(id: id, samplesPath: file.path, language: language)
    }

    func stop() { helper.stop() }
}

/// Apple's model runs inside a macOS service rather than the app, so its usage is read from
/// that service. Anything else using the service at the same time is counted too.
private struct AppleComparisonTranscriber: ComparisonTranscribing {
    let loadSeconds: Double? = nil
    private let service: SpeechTranscriptionService

    /// Shares dictation's service unless the comparison is in another language.
    init(dictationService: SpeechTranscriptionService, language: String?) async throws {
        if let language, dictationService.resolvedLocale.language.languageCode?.identifier != language {
            service = SpeechTranscriptionService(preferredLocale: Locale(identifier: language))
        } else {
            service = dictationService
        }
        if !service.isReady { await service.prepare() }
        guard service.isReady else { throw ComparisonError.appleSpeechUnavailable(service.loadError) }
        // As with the helper, the first run is slower and isn't measured.
        _ = await service.transcribe(samples: [Float](repeating: 0, count: 16_000), sampleRate: RecordingDecoder.sampleRate)
    }

    var pids: [pid_t] { ProcessResources.pids(named: "localspeechrecognition") }

    func transcribe(id: String, samples: [Float], language: String?) async throws -> (text: String, seconds: Double) {
        let start = ContinuousClock.now
        let text = await service.transcribe(samples: samples, sampleRate: RecordingDecoder.sampleRate)?.text ?? ""
        return (text.trimmingCharacters(in: .whitespacesAndNewlines), (ContinuousClock.now - start) / .seconds(1))
    }

    func stop() {}
}

/// Decodes a saved recording once, so both models hear exactly the same samples.
enum RecordingDecoder {
    static let sampleRate: Double = 16_000

    static func samples(of url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)
        else { throw AudioFormatConverter.ConversionError.bufferAllocationFailed }
        try file.read(into: buffer)
        let mono = floats(in: buffer)
        guard file.processingFormat.sampleRate != sampleRate else { return mono }
        return floats(in: try AudioFormatConverter.convert(samples: mono, sampleRate: file.processingFormat.sampleRate, to: target))
    }

    /// The first channel; recordings are mono.
    private static func floats(in buffer: AVAudioPCMBuffer) -> [Float] {
        guard let channel = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }
}
