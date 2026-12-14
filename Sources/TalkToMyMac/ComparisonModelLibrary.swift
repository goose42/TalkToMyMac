import Foundation
import Observation
import TalkToMyMacCore

/// The speech models the app can download, for dictation and the Compare Models window. Nothing
/// is downloaded until `download` is called. Delete through `DictationModels`, which stops using
/// the model first.
@MainActor
@Observable
final class ComparisonModelLibrary {
    enum State: Equatable {
        /// This build of the app doesn't include what the model runs on.
        case unavailable
        case notDownloaded
        case downloading(Double)
        case ready
        case failed(String)
    }

    /// Called when a model finishes downloading.
    @ObservationIgnored var onDownloaded: (ComparisonModel) -> Void = { _ in }

    private var states: [String: State] = [:]
    @ObservationIgnored private var downloads: [String: Task<Void, Never>] = [:]

    init() { refresh() }

    func state(of model: ComparisonModel) -> State { states[model.id] ?? .notDownloaded }

    /// Re-reads what's on disk.
    func refresh() {
        for model in ComparisonModel.all where downloads[model.id] == nil {
            guard TranscriberHelper.isAvailable(for: model) else {
                states[model.id] = .unavailable
                continue
            }
            let isReady = Self.isOnDisk(model)
            if case .failed = states[model.id], !isReady { continue }
            states[model.id] = isReady ? .ready : .notDownloaded
        }
    }

    func download(_ model: ComparisonModel) {
        guard downloads[model.id] == nil, let directory = Self.directory(of: model) else { return }
        states[model.id] = .downloading(0)
        downloads[model.id] = Task {
            let result = await Self.fetch(model, to: directory) { [weak self] in
                self?.states[model.id] = .downloading($0)
            }
            downloads[model.id] = nil
            switch result {
            case .success:
                states[model.id] = Self.isOnDisk(model) ? .ready : .failed("The download is incomplete.")
                if states[model.id] == .ready { onDownloaded(model) }
            case .failure(let error): states[model.id] = Task.isCancelled ? .notDownloaded : .failed(error.localizedDescription)
            }
        }
    }

    func cancelDownload(of model: ComparisonModel) { downloads[model.id]?.cancel() }

    func delete(_ model: ComparisonModel) {
        guard downloads[model.id] == nil, Self.isDeletable(model), let directory = Self.directory(of: model) else { return }
        do {
            try FileManager.default.removeItem(at: directory)
            states[model.id] = .notDownloaded
            refresh()
        } catch {
            states[model.id] = .failed("Couldn't delete the model files: \(error.localizedDescription)")
        }
    }

    // MARK: Files

    /// Apple's model belongs to macOS.
    static func isDeletable(_ model: ComparisonModel) -> Bool { model.folderName != nil }

    /// What's on disk, including models this build can't run.
    var deletableModels: [ComparisonModel] {
        ComparisonModel.all.filter {
            Self.isDeletable($0) && [.ready, .unavailable].contains(state(of: $0)) && Self.isOnDisk($0)
        }
    }

    static func directory(of model: ComparisonModel) -> URL? {
        model.folderName.map {
            ParakeetTranscriptionService.modelDirectory.deletingLastPathComponent()
                .appendingPathComponent($0, isDirectory: true)
        }
    }

    static func sizeOnDisk(_ model: ComparisonModel) -> Int64 {
        guard let directory = directory(of: model) else { return 0 }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey]
        let files = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: Array(keys))
        return (files?.compactMap { try? ($0 as? URL)?.resourceValues(forKeys: keys).totalFileAllocatedSize } ?? [])
            .reduce(0) { $0 + Int64($1) }
    }

    static func isOnDisk(_ model: ComparisonModel) -> Bool {
        guard let directory = directory(of: model) else { return true }
        let files = FileManager.default
        return !files.fileExists(atPath: partialMarker(for: directory).path) && model.requiredFiles.allSatisfy {
            files.fileExists(atPath: directory.appendingPathComponent($0).path)
        }
    }

    /// Exists while a download is unfinished, since a folder can look complete before it is.
    private static func partialMarker(for directory: URL) -> URL {
        directory.deletingLastPathComponent().appendingPathComponent(".\(directory.lastPathComponent).partial")
    }

    private static func fetch(_ model: ComparisonModel, to directory: URL,
                              progress: @MainActor (Double) -> Void) async -> Result<Void, Error> {
        let files = FileManager.default
        let marker = partialMarker(for: directory)
        do {
            try files.createDirectory(at: directory.deletingLastPathComponent(), withIntermediateDirectories: true)
            files.createFile(atPath: marker.path, contents: nil)
            let helper = try TranscriberHelper(for: model)
            defer { helper.stop() }
            try await helper.download(model, to: directory, progress: progress)
            try files.removeItem(at: marker)
            return .success(())
        } catch {
            try? files.removeItem(at: directory)
            try? files.removeItem(at: marker)
            return .failure(error)
        }
    }
}
