import AVFoundation
import Foundation
import Observation
import TalkToMyMacCore

/// Dictates with any downloaded model other than Parakeet v3, by keeping it loaded in a helper
/// process: MLX models can't run inside the app, and a crash in one can't take the app down.
///
/// `@unchecked Sendable` as for `ParakeetTranscriptionService`: everything that changes it runs
/// on the main actor, and the recording pipeline only reads `state`.
@available(macOS 26.0, *)
@Observable
final class HelperTranscriptionService: @unchecked Sendable {
    /// The model that's loaded or loading; nil when none is.
    private(set) var model: ComparisonModel?
    /// Where `model` is: `.loading`, `.ready` or `.failed`, or `.downloaded` when there is none.
    private(set) var state: ExternalModelState = .downloaded

    @ObservationIgnored private var helper: TranscriberHelper?
    /// The last transcription asked for. A helper answers one at a time.
    @ObservationIgnored private var lastTranscription: Task<String?, Never>?

    private static let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: TranscriberHelper.sampleRate, channels: 1, interleaved: false)!

    /// Loads `model` in place of any other.
    @MainActor
    func load(_ model: ComparisonModel) async {
        if self.model == model, state == .loading || state == .ready { return }
        unload()
        guard let directory = ComparisonModelLibrary.directory(of: model) else { return }
        self.model = model
        state = .loading
        do {
            let helper = try TranscriberHelper(for: model)
            self.helper = helper
            do {
                _ = try await helper.load(model, from: directory)
                // Unloaded or replaced meanwhile.
                guard self.helper === helper else { return }
                state = .ready
            } catch {
                helper.stop()
                guard self.helper === helper else { return }
                throw error
            }
        } catch {
            helper = nil
            state = .failed("Couldn't load the model: \(error.localizedDescription)")
        }
    }

    /// Ends the helper, which frees the model's memory.
    @MainActor
    func unload() {
        helper?.stop()
        helper = nil
        model = nil
        state = .downloaded
    }

    /// Nil if the model isn't loaded, failed, took too long or heard nothing.
    func transcribe(samples: [Float], sampleRate: Double, language: String?) async -> String? {
        do {
            let buffer = try AudioFormatConverter.convert(samples: samples, sampleRate: sampleRate, to: Self.targetFormat)
            let resampled = Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
            return await enqueue(resampled, language: language)
        } catch {
            print("[HelperTranscriptionService] Audio conversion failed: \(error)")
            return nil
        }
    }

    @MainActor
    private func enqueue(_ samples: [Float], language: String?) async -> String? {
        let previous = lastTranscription
        let transcription = Task {
            _ = await previous?.value
            return await run(samples, language: language)
        }
        lastTranscription = transcription
        return await transcription.value
    }

    @MainActor
    private func run(_ samples: [Float], language: String?) async -> String? {
        guard state == .ready, let helper, let model else { return nil }
        let timeout = TranscriptionDeadline.timeout(audioSeconds: Double(samples.count) / TranscriberHelper.sampleRate)
        let result = await withDeadline(timeout) { () -> Result<String, Error> in
            do {
                return .success(try await helper.transcribe(id: UUID().uuidString, samples: samples, language: language).text)
            } catch {
                return .failure(error)
            }
        }
        switch result {
        case .success(let text):
            return text.isEmpty ? nil : text
        case .failure(TranscriberHelper.HelperError.model(let message)):
            print("[HelperTranscriptionService] Transcription failed: \(message)")
        case .failure, nil:
            // It crashed or got stuck. Start it again, ready for the next dictation.
            print("[HelperTranscriptionService] \(model.name) stopped responding")
            if self.helper === helper {
                unload()
                Task { await load(model) }
            }
        }
        return nil
    }
}
