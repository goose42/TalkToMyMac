import AppKit
import SwiftUI
import TalkToMyMacCore

/// Allows selecting text without activating the menu-bar app when results arrive.
final class CommandPanel: NSPanel {
    override var canBecomeKey: Bool { true }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        level = .screenSaver
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    }
}

struct CommandPanelView: View {
    let state: CommandState
    let dismiss: () -> Void
    @State private var copied = false

    private var title: String {
        switch state {
        case .listening: "Listening…"
        case .transcribing: "Transcribing…"
        case .searching: "Searching the web…"
        case .summarizing: "Summarizing…"
        case .finished, .failed: "Web Search"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(title, systemImage: "sparkle.magnifyingglass").font(.headline)
                Spacer()
                switch state {
                case .finished, .failed, .listening: EmptyView()
                default: ProgressView().controlSize(.small)
                }
                Button(action: dismiss) { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Dismiss web search")
            }
            switch state {
            case .failed(let message):
                Text(message).fixedSize(horizontal: false, vertical: true)
            case .finished(let result):
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(result.question).font(.title3.weight(.semibold))
                        if let text = result.answer { Text(text).lineSpacing(3) }
                        if let notice = result.notice { Text(notice).foregroundStyle(.secondary) }
                        Divider()
                        Text("Sources").font(.headline)
                        ForEach(Array(result.sources.enumerated()), id: \.offset) { index, source in
                            VStack(alignment: .leading, spacing: 4) {
                                Link(destination: source.url) {
                                    Text("[\(index + 1)] \(source.title)").lineLimit(2)
                                }.help(source.url.absoluteString)
                                Text(source.url.host ?? "").font(.caption).foregroundStyle(.secondary)
                                if result.answer == nil {
                                    Text(String(source.snippet.prefix(300))).font(.callout)
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                }
                Divider()
                HStack {
                    Text(result.provider.displayName).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if let answer = result.answer {
                        Button(copied ? "Copied" : "Copy") {
                            let board = NSPasteboard.general
                            board.clearContents()
                            copied = board.setString(answer, forType: .string)
                        }
                    }
                }
            default: EmptyView()
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }
}
