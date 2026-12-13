import SwiftUI
import TalkToMyMacCore

/// One comparison: its progress while it runs, then a Review page for judging the recordings
/// the models disagree on, and a Results page with the totals.
@available(macOS 26.0, *)
struct ComparisonResultsView: View {
    let run: ComparisonRun
    let store: ComparisonStore
    let runner: ComparisonRunner

    private enum Page: String, CaseIterable {
        case review = "Review"
        case results = "Results"
    }

    /// Which model wrote which transcript is hidden until it's judged.
    @AppStorage("comparisonHidesNames") private var hidesNames = true
    @AppStorage("comparisonWordsOnly") private var wordsOnly = true
    @State private var page: Page = .review
    @State private var data: ComparisonData?

    var body: some View {
        Group {
            if let progress = runner.progress, progress.runID == run.id {
                running(progress)
            } else if let data {
                VStack(spacing: 0) {
                    if !data.isComplete { incompleteBar(data) }
                    switch page {
                    case .review:
                        ComparisonReviewView(run: run, data: data, hidesNames: hidesNames, onVerdict: judge)
                    case .results where hidesNames && data.unjudgedCount > 0:
                        resultsHidden(data)
                    case .results:
                        ComparisonTotalsView(run: run, data: data)
                    }
                }
            } else {
                // Something has to be here for `onAppear` to run and load the data.
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle("\(ComparisonRun.name(of: run.modelA)) vs. \(ComparisonRun.name(of: run.modelB))")
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("Page", selection: $page) {
                    ForEach(Page.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
            }
            ToolbarItem {
                Menu {
                    Toggle("Hide Model Names", isOn: $hidesNames)
                    Toggle("Ignore Case and Punctuation", isOn: $wordsOnly)
                } label: {
                    Label("View Options", systemImage: "line.3.horizontal.decrease")
                }
                .help("View options")
            }
        }
        .onAppear(perform: reload)
        .onChange(of: wordsOnly) { reload() }
        .onChange(of: runner.progress?.runID) { reload() }
    }

    private func reload() {
        data = ComparisonData(run: run, store: store, mode: wordsOnly ? .wordsOnly : .exact)
    }

    private func judge(_ verdict: ComparisonVerdict, on recordingID: String) {
        store.save(verdict, on: recordingID, run: run.id)
        data?.verdicts[recordingID] = verdict
    }

    private func running(_ progress: ComparisonRunner.Progress) -> some View {
        VStack(spacing: 12) {
            ProgressView(value: Double(progress.completed), total: Double(max(progress.total, 1))) {
                Text(Self.title(of: progress))
            } currentValueLabel: {
                Text("\(progress.completed.formatted()) of \(progress.total.formatted()) transcriptions")
                    .monospacedDigit()
            }
            Button("Stop") { runner.cancel() }
        }
        .frame(width: 380)
        .frame(maxHeight: .infinity)
    }

    private static func title(of progress: ComparisonRunner.Progress) -> String {
        let name = ComparisonRun.name(of: progress.modelID)
        switch progress.step {
        case .loading: return "Loading \(name)… The first time can take a minute."
        case .transcribing: return "Transcribing with \(name)…"
        case .waitingForDictation: return "Paused while you dictate…"
        }
    }

    private func incompleteBar(_ data: ComparisonData) -> some View {
        VStack(spacing: 0) {
            HStack {
                Label(runner.failures[run.id].map { "Stopped early: \($0)" } ?? "This comparison isn't finished.",
                      systemImage: "exclamationmark.triangle")
                Spacer()
                Button("Resume") { runner.start(run) }
                    .disabled(runner.progress != nil)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
        }
    }

    private func resultsHidden(_ data: ComparisonData) -> some View {
        ContentUnavailableView {
            Label("Results Are Hidden", systemImage: "eye.slash")
        } description: {
            Text("Speed and totals would give away which model is which. "
                 + "\(data.unjudgedCount.formatted()) recordings are left to judge.")
        } actions: {
            Button("Show Names and Results") { hidesNames = false }
        }
    }
}

/// Everything saved about a comparison, with the transcripts already lined up.
@MainActor
struct ComparisonData {
    let recordings: [String: ComparisonRecording]
    let recordingCount: Int
    let outputsA: [String: ComparisonOutput]
    let outputsB: [String: ComparisonOutput]
    let usageA: ResourceUsage?
    let usageB: ResourceUsage?
    let mode: WordAlignment.Mode
    /// Over the recordings both models have transcribed.
    let summary: ComparisonSummary
    var verdicts: [String: ComparisonVerdict]

    init(run: ComparisonRun, store: ComparisonStore, mode: WordAlignment.Mode) {
        let list = store.recordings(run: run.id)
        let a = store.outputs(run: run.id, model: run.modelA), b = store.outputs(run: run.id, model: run.modelB)
        recordings = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        recordingCount = list.count
        outputsA = a
        outputsB = b
        usageA = store.usage(run: run.id, model: run.modelA)
        usageB = store.usage(run: run.id, model: run.modelB)
        self.mode = mode
        verdicts = store.verdicts(run: run.id)
        // A clip either model failed on has nothing to compare.
        summary = ComparisonSummary(pairs: list.compactMap { recording in
            guard let first = a[recording.id], let second = b[recording.id],
                  first.error == nil, second.error == nil else { return nil }
            return TranscriptPair(id: recording.id, a: first.text, b: second.text)
        }, mode: mode)
    }

    var isComplete: Bool { outputsA.count == recordingCount && outputsB.count == recordingCount }

    var differing: [ComparisonSummary.Entry] { summary.ranked.filter { $0.changes > 0 } }

    var unjudgedCount: Int { differing.count { verdicts[$0.id] == nil } }
}

// MARK: - Review

/// The recordings the models disagree on, biggest difference first, and the selected one's two
/// transcripts with the differing words marked.
@available(macOS 26.0, *)
private struct ComparisonReviewView: View {
    let run: ComparisonRun
    let data: ComparisonData
    let hidesNames: Bool
    let onVerdict: (ComparisonVerdict, String) -> Void

    @State private var selection: String?
    @State private var showsIdentical = false
    @State private var player = RecordingPlayer()

    private var entries: [ComparisonSummary.Entry] { showsIdentical ? data.summary.ranked : data.differing }

    var body: some View {
        HSplitView {
            list.frame(minWidth: 220, idealWidth: 260, maxWidth: 360)
            Group {
                if let selection, let recording = data.recordings[selection],
                   let a = data.outputsA[selection]?.text, let b = data.outputsB[selection]?.text {
                    detail(recording, a: a, b: b)
                } else if entries.isEmpty {
                    ContentUnavailableView("No Differences", systemImage: "equal.circle",
                                           description: Text("The models agreed on every recording they both transcribed."))
                } else {
                    ContentUnavailableView("No Recording Selected", systemImage: "waveform")
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if selection == nil { selection = (nextUnjudged(after: nil) ?? entries.first)?.id } }
        .onChange(of: selection, initial: true) {
            player.stop()
            player.load(selection.flatMap(AudioCapture.recordingURL(id:)))
        }
        .onDisappear { player.stop() }
    }

    private var list: some View {
        VStack(spacing: 0) {
            List(entries, selection: $selection) { entry in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preview(entry.id))
                            .lineLimit(1)
                        Text(entry.changes == 0 ? "Identical" : "\(entry.changes) word\(entry.changes == 1 ? "" : "s") differ\(entry.changes == 1 ? "s" : "")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if data.verdicts[entry.id] != nil {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .accessibilityLabel("Judged")
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("\(data.differing.count.formatted()) of \(data.summary.ranked.count.formatted()) differ · "
                     + "\(data.unjudgedCount.formatted()) left to judge")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                Toggle("Show identical", isOn: $showsIdentical)
                    .controlSize(.small)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
        }
    }

    private func detail(_ recording: ComparisonRecording, a: String, b: String) -> some View {
        let aFirst = showsAFirst(recording.id)
        let verdict = data.verdicts[recording.id]
        let showsNames = !hidesNames || verdict != nil
        let alignment = WordAlignment(aFirst ? a : b, aFirst ? b : a, mode: data.mode)
        return VStack(spacing: 0) {
            Form {
                Section {
                    if player.isAvailable {
                        RecordingRow(player: player)
                    } else {
                        Text("The recording is no longer on disk.").foregroundStyle(.secondary)
                    }
                }
                Section(title(first: true, aFirst: aFirst, showsNames: showsNames)) { transcript(alignment.first) }
                Section(title(first: false, aFirst: aFirst, showsNames: showsNames)) { transcript(alignment.second) }
                // Hidden until judged: it usually matches one of the models word for word.
                if showsNames {
                    Section("Saved When You Dictated · \(recording.savedModelID.map(ComparisonRun.name) ?? "Unknown model")") {
                        Text(recording.savedText).textSelection(.enabled)
                    }
                }
            }
            .formStyle(.grouped)
            Divider()
            verdictBar(recording.id, aFirst: aFirst, current: verdict)
        }
    }

    private func showsAFirst(_ id: String) -> Bool {
        !hidesNames || BlindOrder.showsAFirst(recordingID: id, seed: run.seed)
    }

    /// The transcript shown first. Always using the same model's would give away which is which.
    private func preview(_ id: String) -> String {
        let a = data.outputsA[id]?.text ?? "", b = data.outputsB[id]?.text ?? ""
        let (first, second) = showsAFirst(id) ? (a, b) : (b, a)
        return first.isEmpty ? second : first
    }

    private func title(first: Bool, aFirst: Bool, showsNames: Bool) -> String {
        guard showsNames else { return first ? "Transcript 1" : "Transcript 2" }
        return ComparisonRun.name(of: first == aFirst ? run.modelA : run.modelB)
    }

    @ViewBuilder
    private func transcript(_ words: [WordAlignment.Word]) -> some View {
        if words.isEmpty {
            Text("Nothing was heard.").foregroundStyle(.secondary)
        } else {
            Text(Self.highlighted(words))
                .font(.title3)
                .lineSpacing(4)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Differing words are underlined as well as tinted, so they don't rely on colour.
    private static func highlighted(_ words: [WordAlignment.Word]) -> AttributedString {
        var text = AttributedString()
        for (index, word) in words.enumerated() {
            if index > 0 { text += AttributedString(" ") }
            var run = AttributedString(word.text)
            if word.isChanged {
                run.backgroundColor = .orange.opacity(0.3)
                run.underlineStyle = .single
            }
            text += run
        }
        return text
    }

    private func verdictBar(_ id: String, aFirst: Bool, current: ComparisonVerdict?) -> some View {
        HStack(spacing: 8) {
            verdictButton("1 Is Better", key: "1", aFirst ? .a : .b, id, current)
            verdictButton("2 Is Better", key: "2", aFirst ? .b : .a, id, current)
            verdictButton("Tie", key: "3", .tie, id, current)
            verdictButton("Both Wrong", key: "4", .neither, id, current)
            Spacer()
            Button(player.isPlaying ? "Pause" : "Play", systemImage: player.isPlaying ? "pause.fill" : "play.fill",
                   action: player.togglePlayback)
                .keyboardShortcut("p", modifiers: [])
                .disabled(!player.isAvailable)
                .help("Play the recording (P)")
        }
        .padding(12)
    }

    private func verdictButton(_ title: String, key: KeyEquivalent, _ verdict: ComparisonVerdict, _ id: String,
                               _ current: ComparisonVerdict?) -> some View {
        Button {
            let next = current == nil ? nextUnjudged(after: id) : nil
            onVerdict(verdict, id)
            // Changing an earlier judgement stays put.
            if let next { selection = next.id }
        } label: {
            Label(title, systemImage: current == verdict ? "checkmark.circle.fill" : "circle")
        }
        .keyboardShortcut(key, modifiers: [])
        .help("\(title) (\(String(key.character)))")
    }

    /// The next difference to judge below `id`, wrapping round to the top.
    private func nextUnjudged(after id: String?) -> ComparisonSummary.Entry? {
        let all = data.differing
        let start = id.flatMap { id in all.firstIndex { $0.id == id } }.map { $0 + 1 } ?? 0
        return (all[start...] + all[..<start]).first { data.verdicts[$0.id] == nil && $0.id != id }
    }
}

// MARK: - Results

/// The totals side by side.
@available(macOS 26.0, *)
private struct ComparisonTotalsView: View {
    let run: ComparisonRun
    let data: ComparisonData

    private struct Row: Identifiable {
        let id: String
        let a: String
        let b: String
    }

    var body: some View {
        let tally = VerdictTally(data.verdicts.values)
        Form {
            Section {
                table([Row(id: "Judged better", a: tally.a.formatted(), b: tally.b.formatted())])
                LabeledContent("Ties", value: tally.tie.formatted())
                LabeledContent("Both wrong", value: tally.neither.formatted())
                LabeledContent("Left to judge", value: data.unjudgedCount.formatted())
            } header: {
                Text("Your Judgements")
            }

            Section {
                LabeledContent("Words that differ", value: Self.percent(data.summary.disagreement))
                LabeledContent("Recordings that differ",
                               value: "\(data.summary.differingCount.formatted()) of \(data.summary.ranked.count.formatted())")
                table([
                    Row(id: "Differs from saved transcript", a: savedDisagreement(data.outputsA), b: savedDisagreement(data.outputsB)),
                    Row(id: "Failed or heard nothing", a: empties(data.outputsA), b: empties(data.outputsB)),
                ])
            } header: {
                Text("Transcripts")
            } footer: {
                note("These show how much the transcripts differ, not which is right. Recordings are compressed "
                     + "when they're saved, so even the model you dictated with won't match its saved transcripts exactly.")
            }

            Section {
                table(resourceRows)
            } header: {
                Text("Speed and Resources")
            } footer: {
                note("Measured while transcribing, without loading the model. CPU, GPU and energy are per minute of "
                     + "audio. macOS doesn't report how busy the Neural Engine is, only the memory it holds."
                     + (usesApple ? " Apple Speech runs inside a macOS service, so its figures (≈) are approximate and "
                        + "include anything else using it." : ""))
            }
        }
        .formStyle(.grouped)
    }

    private func table(_ rows: [Row]) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 8) {
            GridRow {
                Color.clear.frame(maxWidth: .infinity, maxHeight: 1)
                ForEach([run.modelA, run.modelB], id: \.self) { model in
                    Text(ComparisonRun.name(of: model)).frame(width: 170, alignment: .trailing)
                }
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            ForEach(rows) { row in
                Divider()
                GridRow {
                    Text(row.id).frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.a).monospacedDigit()
                    Text(row.b).monospacedDigit()
                }
            }
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
    }

    // MARK: Figures

    private var usesApple: Bool { [run.modelA, run.modelB].contains(ComparisonModel.apple.id) }

    private var resourceRows: [Row] {
        func row(_ title: String, _ figure: (String, [String: ComparisonOutput], ResourceUsage?) -> String?) -> Row {
            Row(id: title, a: figure(run.modelA, data.outputsA, data.usageA) ?? "—",
                b: figure(run.modelB, data.outputsB, data.usageB) ?? "—")
        }
        /// A resource figure, marked as approximate for Apple's model.
        func usage(_ title: String, _ figure: @escaping (ResourceUsage, _ audioMinutes: Double) -> String?) -> Row {
            row(title) { model, outputs, usage in
                let minutes = timings(outputs).reduce(0) { $0 + $1.units } / 60
                guard let usage, minutes > 0, let text = figure(usage, minutes) else { return nil }
                return model == ComparisonModel.apple.id ? "≈ \(text)" : text
            }
        }
        return [
            row("Speed") { _, outputs, _ in
                LatencyStats.perUnit(timings(outputs)).map { "\(Self.number(1 / $0.mean, 0))× real time" }
            },
            row("Average per recording") { _, outputs, _ in
                LatencyStats.perSample(timings(outputs).map(\.time)).map { "\(Self.number($0.mean * 1_000, 0)) ms" }
            },
            row("Slowest 1% of recordings") { _, outputs, _ in
                LatencyStats.perSample(timings(outputs).map(\.time)).map { "\(Self.number($0.p99 * 1_000, 0)) ms" }
            },
            row("Time to load") { _, _, usage in usage?.loadSeconds.map { "\(Self.number($0, 1)) s" } },
            usage("Peak memory") { usage, _ in Self.bytes(usage.peakMemoryBytes) },
            usage("Peak Neural Engine memory") { usage, _ in Self.bytes(usage.peakNeuralMemoryBytes) },
            usage("CPU time") { "\(Self.number($0.cpuSeconds / $1, 2)) s" },
            row("GPU time") { model, outputs, usage in
                let minutes = timings(outputs).reduce(0) { $0 + $1.units } / 60
                guard model != ComparisonModel.apple.id, minutes > 0, let gpu = usage?.gpuSeconds else { return nil }
                return "\(Self.number(gpu / minutes, 2)) s"
            },
            usage("Energy") { "\(Self.number($0.energyJoules / $1, 1)) J" },
        ]
    }

    /// Model time against audio length for each recording that was transcribed.
    private func timings(_ outputs: [String: ComparisonOutput]) -> [(time: Double, units: Double)] {
        outputs.compactMap { id, output in
            guard output.error == nil, let recording = data.recordings[id] else { return nil }
            return (output.seconds, recording.audioSeconds)
        }
    }

    private func savedDisagreement(_ outputs: [String: ComparisonOutput]) -> String {
        let pairs = outputs.compactMap { id, output in
            output.error == nil ? data.recordings[id].map { TranscriptPair(id: id, a: $0.savedText, b: output.text) } : nil
        }
        return Self.percent(ComparisonSummary(pairs: pairs, mode: data.mode).disagreement)
    }

    private func empties(_ outputs: [String: ComparisonOutput]) -> String {
        outputs.values.count { $0.text.isEmpty }.formatted()
    }

    private static func percent(_ value: Double?) -> String {
        value?.formatted(.percent.precision(.fractionLength(1))) ?? "—"
    }

    private static func number(_ value: Double, _ digits: Int) -> String {
        value.formatted(.number.precision(.fractionLength(digits)))
    }

    private static func bytes(_ count: Int64) -> String { count.formatted(.byteCount(style: .memory)) }
}
