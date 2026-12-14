import SwiftUI
import TalkToMyMacCore

/// Settings tab for choosing the models: which one transcribes speech (Apple's on-device
/// model, or one the app downloads and hosts), and which one formats transcripts. A provider
/// that needs setup gets a Configuration row leading to its own page.
@available(macOS 26.0, *)
struct ModelsView: View {
    let groqFormatter: GroqFormatter
    let openRouterFormatter: OpenRouterFormatter
    let models: DictationModels
    @Bindable var settings: FormattingSettings
    /// Opens the Compare Models window.
    let onCompare: () -> Void

    /// The external model the picker shows, kept while Apple's is in use.
    @State private var externalEngine: TranscriptionEngine = .parakeetTDTv3
    @State private var pendingDelete: ComparisonModel?
    @State private var path: [ProviderConfigurationRoute] = []
    /// Bumped whenever the page reappears, so configuration summaries (e.g. whether an API
    /// key is saved) are re-read after returning from a provider's page.
    @State private var summaryRefresh = 0

    var body: some View {
        NavigationStack(path: $path) {
            Form {
                speechSection
                downloadedSection

                Section {
                    Picker("Formatting model", selection: $settings.provider) {
                        ForEach(FormattingProvider.allCases, id: \.self) { provider in
                            Text(provider.displayName).tag(provider)
                        }
                    }
                } header: {
                    Text("Provider")
                } footer: {
                    Text("This picks the model that formats the transcript. "
                         + "Dictionary suggestions always use the on-device model.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if settings.provider.hasConfiguration {
                    Section("Configuration") {
                        NavigationLink(value: ProviderConfigurationRoute(provider: settings.provider)) {
                            LabeledContent(settings.provider.displayName) {
                                Text(ProviderConfigurationView.summary(for: settings.provider, settings: settings))
                                    .id(summaryRefresh)
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .onAppear {
                summaryRefresh += 1
                models.library.refresh()
                if settings.transcriptionEngine.isExternal { externalEngine = settings.transcriptionEngine }
            }
            .confirmationDialog(
                "Delete the \(pendingDelete?.name ?? "") model files?",
                isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
                presenting: pendingDelete
            ) { model in
                Button("Delete", role: .destructive) { models.delete(model) }
            } message: { model in
                Text(models.deletionMessage(for: model))
            }
            .navigationDestination(for: ProviderConfigurationRoute.self) { route in
                ProviderConfigurationView(provider: route.provider, groqFormatter: groqFormatter,
                                          openRouterFormatter: openRouterFormatter,
                                          settings: settings) { path.removeLast() }
            }
        }
    }

    // MARK: Speech-to-text

    private var usesExternalModel: Binding<Bool> {
        Binding(get: { settings.transcriptionEngine.isExternal },
                set: { models.select($0 ? externalEngine : .appleOnDevice) })
    }

    private var chosenEngine: Binding<TranscriptionEngine> {
        Binding(get: { externalEngine },
                set: {
                    externalEngine = $0
                    models.select($0)
                })
    }

    private var speechSection: some View {
        Section {
            Toggle("Use an external speech model", isOn: usesExternalModel)

            Picker("Model", selection: chosenEngine) {
                let engines = TranscriptionEngine.allCases.filter(\.isExternal)
                choices("Downloaded", engines.filter { models.library.state(of: $0.model) == .ready })
                choices("Needs Downloading", engines.filter {
                    ![.ready, .unavailable].contains(models.library.state(of: $0.model))
                })
                // Can't be used, but the picker must be able to show it if it's already chosen.
                choices("Not in This Build", engines.filter {
                    $0 == externalEngine && models.library.state(of: $0.model) == .unavailable
                })
            }
            .disabled(!settings.transcriptionEngine.isExternal)

            if externalEngine.model.isEnglishOnly {
                LabeledContent("Language", value: "English only")
            } else {
                Picker("Language", selection: $settings.parakeetLanguage) {
                    Text("Automatic").tag(ParakeetLanguage?.none)
                    Divider()
                    ForEach(ParakeetLanguage.sortedByName(), id: \.self) { language in
                        Text(language.displayName()).tag(Optional(language))
                    }
                }
                .disabled(!settings.transcriptionEngine.isExternal)
            }

            LabeledContent("Status") {
                HStack(spacing: 12) {
                    statusView
                    statusButton
                }
            }

            ForEach(notes, id: \.self) { note in
                Label(note, systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
            }

            LabeledContent("Compare models on your recordings") {
                Button("Compare Models…", action: onCompare)
            }
        } header: {
            Text("Speech-to-Text")
        } footer: {
            Text("External models run on this Mac once downloaded, so nothing you say leaves it. "
                 + "Apple's speech model transcribes instead until the model has loaded, or if it fails. "
                 + languageNote)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func choices(_ title: String, _ engines: [TranscriptionEngine]) -> some View {
        if !engines.isEmpty {
            Section(title) {
                ForEach(engines, id: \.self) { Text($0.displayName).tag($0) }
            }
        }
    }

    private var languageNote: String {
        if externalEngine.model.isEnglishOnly { return "" }
        return externalEngine.model.needsLanguage
            ? "\(externalEngine.displayName) can't detect the language, so Automatic uses your Mac's."
            : "Automatic lets the model detect the language."
    }

    /// What to know about the chosen model before dictating with it.
    private var notes: [String] {
        let model = externalEngine.model
        var notes = [model.caveat].compactMap(\.self)
        if let memory = model.memoryBytes, model.isHeavy(forMemory: Int64(ProcessInfo.processInfo.physicalMemory)) {
            notes.append("Uses up to \(memory.formatted(.byteCount(style: .memory))) of memory while loaded, "
                         + "over half of what this Mac has.")
        }
        return notes
    }

    @ViewBuilder
    private var statusView: some View {
        switch models.state(of: externalEngine) {
        case .notDownloaded:
            Text("Not downloaded").foregroundStyle(.secondary)
        case .downloading:
            if case .downloading(let fraction) = models.library.state(of: externalEngine.model) {
                ProgressView(value: fraction).frame(width: 140)
            }
        case .downloaded:
            Text("Not loaded").foregroundStyle(.secondary)
        case .loading:
            HStack {
                ProgressView().controlSize(.small)
                Text("Loading…").foregroundStyle(.secondary)
            }
        case .ready:
            Label("In use", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed(let reason):
            Label(reason, systemImage: "xmark.circle.fill")
                .foregroundStyle(.red)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private var statusButton: some View {
        let model = externalEngine.model
        switch models.state(of: externalEngine) {
        case .notDownloaded:
            Button(model.downloadTitle) { models.library.download(model) }
        case .downloading:
            Button("Cancel") { models.library.cancelDownload(of: model) }
        case .downloaded where settings.transcriptionEngine.isExternal:
            Button("Load") { models.select(externalEngine) }
        case .failed where models.library.state(of: model) == .ready:
            Button("Retry") { models.select(externalEngine) }
        case .failed where models.library.state(of: model) != .unavailable:
            Button("Retry") { models.library.download(model) }
        case .downloaded, .loading, .ready, .failed:
            EmptyView()
        }
    }

    @ViewBuilder
    private var downloadedSection: some View {
        let downloaded = models.library.deletableModels
        if !downloaded.isEmpty {
            Section("Downloaded Models") {
                ForEach(downloaded) { model in
                    LabeledContent {
                        HStack(spacing: 12) {
                            Text(ComparisonModelLibrary.sizeOnDisk(model).formatted(.byteCount(style: .file)))
                                .monospacedDigit()
                            Button("Delete…", role: .destructive) { pendingDelete = model }
                                .disabled(!models.canDelete(model))
                        }
                    } label: {
                        Text(model.name)
                        if models.isSelected(model) { Text("Used for dictation") }
                    }
                }
            }
        }
    }
}

extension ComparisonModel {
    var downloadTitle: String {
        downloadBytes.map { "Download (\($0.formatted(.byteCount(style: .file))))" } ?? "Download"
    }
}
