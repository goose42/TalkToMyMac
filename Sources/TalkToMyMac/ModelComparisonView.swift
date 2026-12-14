import SwiftUI
import TalkToMyMacCore

/// The Compare Models window: past comparisons in the sidebar, and either a form to start a
/// new one or the selected comparison's results.
@available(macOS 26.0, *)
struct ModelComparisonView: View {
    let store: ComparisonStore
    let library: ComparisonModelLibrary
    let runner: ComparisonRunner
    let settings: FormattingSettings
    let transcriptionStore: TranscriptionStore

    private enum Selection: Hashable {
        case new
        case run(String)
    }

    @State private var selection: Selection? = .new
    @State private var runs: [ComparisonRun] = []
    @State private var pendingDelete: ComparisonRun?

    var body: some View {
        NavigationSplitView {
            List(selection: $selection) {
                Label("New Comparison", systemImage: "plus").tag(Selection.new)
                if !runs.isEmpty {
                    Section("Comparisons") {
                        ForEach(runs) { run in
                            row(run).tag(Selection.run(run.id))
                                .contextMenu {
                                    Button("Delete…", role: .destructive) { pendingDelete = run }
                                        .disabled(runner.progress?.runID == run.id)
                                }
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 250)
        } detail: {
            if case .run(let id) = selection, let run = runs.first(where: { $0.id == id }) {
                ComparisonResultsView(run: run, store: store, runner: runner).id(id)
            } else {
                NewComparisonView(library: library, runner: runner, settings: settings,
                                  transcriptionStore: transcriptionStore, onStart: start)
            }
        }
        .onAppear { runs = store.runs() }
        .confirmationDialog("Delete this comparison?", isPresented: Binding(
            get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), presenting: pendingDelete) { run in
            Button("Delete", role: .destructive) {
                store.delete(run)
                runs = store.runs()
                if selection == .run(run.id) { selection = .new }
            }
        } message: { _ in
            Text("Its transcripts and your judgements are deleted. Your recordings are kept.")
        }
    }

    private func row(_ run: ComparisonRun) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ComparisonRun.name(of: run.modelA))
            Text("vs. \(ComparisonRun.name(of: run.modelB))")
            HStack(spacing: 4) {
                Text("\(run.createdAt.formatted(date: .abbreviated, time: .shortened)) · \(run.percentage)%")
                if runner.progress?.runID == run.id { ProgressView().controlSize(.mini) }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .lineLimit(1)
        .padding(.vertical, 2)
    }

    private func start(_ run: ComparisonRun, _ recordings: [ComparisonRecording]) -> Bool {
        guard store.insert(run, recordings: recordings) else { return false }
        runs = store.runs()
        selection = .run(run.id)
        runner.start(run)
        return true
    }
}

// MARK: - New comparison

/// Chooses the two models, and how much of the recordings to replay through both.
@available(macOS 26.0, *)
private struct NewComparisonView: View {
    let library: ComparisonModelLibrary
    let runner: ComparisonRunner
    let settings: FormattingSettings
    let transcriptionStore: TranscriptionStore
    /// Returns false if the comparison couldn't be saved.
    let onStart: (ComparisonRun, [ComparisonRecording]) -> Bool

    @State private var modelA: ComparisonModel
    @State private var modelB: ComparisonModel
    @State private var language: ParakeetLanguage?
    @State private var percentage: Double = 10
    @State private var seed = UInt64.random(in: .min ... .max)
    @State private var recordings: [String: ComparisonRecording] = [:]
    @State private var sample: [ComparisonRecording] = []
    @State private var couldNotStart = false

    init(library: ComparisonModelLibrary, runner: ComparisonRunner, settings: FormattingSettings,
         transcriptionStore: TranscriptionStore, onStart: @escaping (ComparisonRun, [ComparisonRecording]) -> Bool) {
        self.library = library
        self.runner = runner
        self.settings = settings
        self.transcriptionStore = transcriptionStore
        self.onStart = onStart
        let current = ComparisonModel(id: settings.transcriptionEngine.modelID) ?? .apple
        _modelA = State(initialValue: current)
        _modelB = State(initialValue: .defaultOpponent(for: current))
        _language = State(initialValue: settings.parakeetLanguage)
    }

    var body: some View {
        Form {
            modelSection("Model A", selection: $modelA, other: modelB)
            modelSection("Model B", selection: $modelB, other: modelA)

            Section {
                LabeledContent("Recordings to replay") {
                    HStack(spacing: 12) {
                        Slider(value: $percentage, in: 1...100) { Text("Recordings to replay") }
                            .labelsHidden()
                            .frame(width: 220)
                        Text("\(Int(percentage))%")
                            .monospacedDigit()
                            .frame(width: 44, alignment: .trailing)
                    }
                }
                LabeledContent("Random sample", value: sampleSummary)
                Picker("Language", selection: $language) {
                    Text("Automatic").tag(ParakeetLanguage?.none)
                    Divider()
                    ForEach(ParakeetLanguage.sortedByName(), id: \.self) { language in
                        Text(language.displayName()).tag(Optional(language))
                    }
                }
            } header: {
                Text("Recordings")
            } footer: {
                Text("The recordings are picked at random from the \(recordings.count.formatted()) that still have "
                     + "their transcript, and both models transcribe the same ones. Model A goes through all of "
                     + "them first, then Model B. With Automatic, Apple Speech uses your Mac's language. "
                     + "Everything runs on this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    if let blocker {
                        Text(blocker).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Compare", action: start)
                        .buttonStyle(.borderedProminent)
                        .keyboardShortcut(.defaultAction)
                        .disabled(blocker != nil)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("New Comparison")
        .onAppear(perform: reload)
        .onChange(of: Int(percentage)) { pickSample() }
        .alert("Couldn't Start the Comparison", isPresented: $couldNotStart) {} message: {
            Text("It couldn't be saved to disk.")
        }
    }

    private func modelSection(_ title: String, selection: Binding<ComparisonModel>, other: ComparisonModel) -> some View {
        Section(title) {
            Picker("Model", selection: selection) {
                let models = ComparisonModel.all.filter { $0 != other }
                choices("Ready to Use", models.filter { library.state(of: $0) == .ready })
                choices("Needs Downloading", models.filter { ![.ready, .unavailable].contains(library.state(of: $0)) })
                choices("Not in This Build", models.filter { library.state(of: $0) == .unavailable })
            }
            ModelStatusRow(model: selection.wrappedValue, library: library, canDelete: runner.progress == nil)
                .id(selection.wrappedValue)
            if let memory = selection.wrappedValue.memoryBytes,
               selection.wrappedValue.isHeavy(forMemory: Int64(ProcessInfo.processInfo.physicalMemory)) {
                Label("Uses up to \(memory.formatted(.byteCount(style: .memory))) of memory, over half of what this Mac has. "
                      + "Other apps may slow down while it runs.", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func choices(_ title: String, _ models: [ComparisonModel]) -> some View {
        if !models.isEmpty {
            Section(title) {
                ForEach(models) { Text($0.name).tag($0) }
            }
        }
    }

    /// Why Compare is unavailable, if it is.
    private var blocker: String? {
        if recordings.isEmpty { return "There are no recordings with transcripts to replay." }
        let unavailable = [modelA, modelB].filter { library.state(of: $0) == .unavailable }
        if !unavailable.isEmpty { return "This build can't run \(unavailable.map(\.name).formatted())." }
        if language == nil, let model = [modelA, modelB].first(where: \.needsLanguage) {
            return "\(model.name) can't detect the language. Choose one above."
        }
        let missing = [modelA, modelB].filter { library.state(of: $0) != .ready }
        if !missing.isEmpty { return "Download \(missing.map(\.name).formatted()) first." }
        if runner.progress != nil { return "Another comparison is running." }
        return nil
    }

    private var sampleSummary: String {
        let minutes = sample.reduce(0) { $0 + $1.audioSeconds } / 60
        let count = "\(sample.count.formatted()) recording\(sample.count == 1 ? "" : "s")"
        return minutes < 1 ? "\(count), under a minute of audio"
            : "\(count), about \(minutes.formatted(.number.precision(.fractionLength(0)))) min of audio"
    }

    private func reload() {
        recordings = Dictionary(transcriptionStore.replayableRecordings().map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        pickSample()
    }

    private func pickSample() {
        sample = RecordingSample.pick(from: Array(recordings.keys), percentage: Int(percentage), seed: seed)
            .compactMap { recordings[$0] }
    }

    private func start() {
        let run = ComparisonRun(id: UUID().uuidString, createdAt: Date(), modelA: modelA.id, modelB: modelB.id,
                                percentage: Int(percentage), seed: seed, language: language?.rawValue)
        couldNotStart = !onStart(run, sample)
    }
}

/// Whether a model is on disk, with a button to download or delete it.
@available(macOS 26.0, *)
private struct ModelStatusRow: View {
    let model: ComparisonModel
    let library: ComparisonModelLibrary
    /// False while a comparison is running, since it may need the files.
    let canDelete: Bool

    @State private var confirmingDelete = false

    var body: some View {
        LabeledContent(model.languages) {
            switch library.state(of: model) {
            case .ready:
                HStack(spacing: 12) {
                    Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    if ComparisonModelLibrary.isDeletable(model) {
                        Button("Delete…", role: .destructive) { confirmingDelete = true }
                            .disabled(!canDelete)
                    }
                }
            case .unavailable:
                Text("To add it, run “make transcriber-mlx”, then “make install”.")
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            case .notDownloaded:
                Button(downloadTitle) { library.download(model) }
            case .downloading(let fraction):
                HStack {
                    ProgressView(value: fraction).frame(width: 140)
                    Button("Cancel") { library.cancelDownload(of: model) }
                }
            case .failed(let reason):
                HStack {
                    Label(reason, systemImage: "xmark.circle.fill").foregroundStyle(.red).lineLimit(2)
                    Button("Retry") { library.download(model) }
                }
            }
        }
        .confirmationDialog("Delete the \(model.name) model files?", isPresented: $confirmingDelete) {
            Button("Delete", role: .destructive) { library.delete(model) }
        } message: {
            Text("This frees \(ComparisonModelLibrary.sizeOnDisk(model).formatted(.byteCount(style: .file))). "
                 + "Saved comparisons are kept, and you can download the model again at any time.")
        }
    }

    private var downloadTitle: String {
        model.downloadBytes.map { "Download (\($0.formatted(.byteCount(style: .file))))" } ?? "Download"
    }
}
