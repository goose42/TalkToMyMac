import FoundationModels
import SwiftUI
import TalkToMyMacCore

/// Separate defaults from the dictation formatter. Capture one snapshot per question.
struct CommandPreferences: DynamicProperty {
    @AppStorage("commandProvider") var provider = FormattingProvider.appleOnDevice
    @AppStorage("commandGroqModel") var groq = GroqModel.default
    @AppStorage("commandOpenRouterModel") var openRouter = OpenRouterModel.default
    @AppStorage("commandInstructions") var instructions = PromptLibrary.webSearch

    func generator(groqFormatter: GroqFormatter, routerFormatter: OpenRouterFormatter) -> CommandAnswerGenerator {
        let prompt = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
        return CommandAnswerGenerator(provider: provider, groq: groq, openRouter: openRouter,
                                      instructions: prompt.isEmpty ? PromptLibrary.webSearch : prompt,
                                      groqFormatter: groqFormatter, routerFormatter: routerFormatter)
    }
}

struct CommandAnswerGenerator: AnswerGenerating {
    let provider: FormattingProvider
    let groq: GroqModel
    let openRouter: OpenRouterModel
    let instructions: String
    let groqFormatter: GroqFormatter
    let routerFormatter: OpenRouterFormatter

    func answer(input: String) async throws -> String {
        switch provider {
        case .appleOnDevice:
            let session = LanguageModelSession(instructions: instructions)
            return try await session.respond(to: input, options: GenerationOptions(
                temperature: WebSearchCommand.temperature, maximumResponseTokens: WebSearchCommand.maximumResponseTokens)).content
        case .groq:
            return try await groqFormatter.respond(model: groq, instructions: instructions, input: input).text
        case .openRouter:
            return try await routerFormatter.respond(model: openRouter, instructions: instructions, input: input).text
        }
    }
}

struct CommandSettingsView: View {
    @Bindable var shortcuts: ShortcutManager
    private var preferences = CommandPreferences()
    @State private var key = ""
    @State private var saved = false
    @State private var testing = false
    @State private var message = ""

    init(shortcuts: ShortcutManager) { self.shortcuts = shortcuts }

    private var enteredKey: String { key.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            Section {
                Toggle("Enable Command Mode", isOn: $shortcuts.commandsEnabled)
                LabeledContent("Hold to ask") {
                    ShortcutRecorderView(shortcut: shortcuts.commandShortcut,
                                         registrationError: shortcuts.commandError,
                                         onListeningChanged: { $0 ? shortcuts.suspend() : shortcuts.resume() },
                                         onCapture: { shortcuts.update(.command, to: $0) },
                                         allowsCommandChord: true)
                }
                Text("Hold the shortcut, ask a question, then release to search. Press Esc to cancel.")
                    .foregroundStyle(.secondary)
            }
            Section("Web Search · TinyFish") {
                SecureField("API key", text: $key, prompt: Text(saved ? "Key saved in Keychain" : "Enter your TinyFish API key"))
                HStack {
                    Button(saved ? "Replace Key" : "Save Key") {
                        if APIKeyStore.tinyFish.save(enteredKey) {
                            saved = true
                            key = ""
                            message = "Key saved in Keychain."
                        } else { message = "Couldn’t save the key." }
                    }.disabled(enteredKey.isEmpty)
                    Button("Remove Key", role: .destructive) {
                        APIKeyStore.tinyFish.delete()
                        saved = APIKeyStore.tinyFish.load() != nil
                        key = ""
                        message = saved ? "Couldn’t remove the key." : "Key removed."
                    }.disabled(!saved)
                    Spacer()
                    Button("Test Connection", action: testConnection)
                        .disabled(!saved && enteredKey.isEmpty)
                    if testing { ProgressView().controlSize(.small) }
                }
                if !message.isEmpty { Text(message).font(.callout) }
                Text("TinyFish receives your transcribed question. Audio stays on this Mac.")
                    .foregroundStyle(.secondary)
            }
            .disabled(testing)
            Section("Answer Generation") {
                Picker("Provider", selection: preferences.$provider) {
                    ForEach(FormattingProvider.allCases, id: \.self) { Text($0.displayName).tag($0) }
                }
                switch preferences.provider {
                case .appleOnDevice:
                    if !SystemLanguageModel.default.isAvailable {
                        Text("Apple Intelligence is unavailable. Search results will still appear.")
                    }
                case .groq:
                    Picker("Model", selection: preferences.$groq) {
                        ForEach(GroqModel.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                case .openRouter:
                    Picker("Model", selection: preferences.$openRouter) {
                        ForEach(OpenRouterModel.allCases, id: \.self) { Text($0.displayName).tag($0) }
                    }
                }
                if preferences.provider.hasConfiguration {
                    Text("Your question, prompt and search results go to \(preferences.provider.displayName). Manage the shared API key in Settings → Models.")
                        .foregroundStyle(.secondary)
                }
            }
            Section("Answer Prompt") {
                TextEditor(text: preferences.$instructions)
                    .frame(minHeight: 150)
                    .accessibilityLabel("Answer prompt")
                Button("Restore Default") { preferences.instructions = PromptLibrary.webSearch }
            }
        }
        .formStyle(.grouped)
        .onAppear { saved = APIKeyStore.tinyFish.load() != nil }
    }

    private func testConnection() {
        let token = enteredKey.isEmpty ? APIKeyStore.tinyFish.load() ?? "" : enteredKey
        testing = true
        message = ""
        Task {
            defer { testing = false }
            do {
                _ = try await TinyFishSearchProvider(apiKey: token).search("TinyFish")
                message = enteredKey.isEmpty ? "Connected." : "Connected. Save this key to use it."
            } catch {
                message = (error as? SearchError)?.errorDescription ?? "Connection failed."
            }
        }
    }
}
