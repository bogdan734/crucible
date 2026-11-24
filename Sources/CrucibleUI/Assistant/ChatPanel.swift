import CrucibleAssistant
import SwiftUI

/// The chat beside the 3D view: the conversation, each change with a button to take it back, and the input.
struct ChatPanel: View {
    @Bindable var model: ChatModel
    @AppStorage(AssistantSettings.providerKey) private var provider = AssistantProvider.claude
    @AppStorage(AssistantSettings.modelKey) private var claudeModel = ClaudeProvider.defaultModel
    @AppStorage(AssistantSettings.ollamaModelKey) private var ollamaModel = OllamaProvider.defaultModel

    private var title: String {
        switch provider {
        case .claude: "Claude \(ClaudeProvider.choices.first { $0.id == claudeModel }?.title.components(separatedBy: " · ")[0] ?? claudeModel)"
        case .hybrid: "Авто · Haiku + Opus"
        case .ollama: "Ollama · локально"
        case .local: "Local · свой движок"
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Menu {
                    ForEach(ClaudeProvider.choices, id: \.id) { choice in
                        Toggle("Claude \(choice.title) · платно", isOn: Binding(
                            get: { provider == .claude && claudeModel == choice.id },
                            set: { _ in
                                provider = .claude
                                claudeModel = choice.id
                            }))
                    }
                    Toggle("Авто · Haiku, Opus по необходимости · платно", isOn: Binding(
                        get: { provider == .hybrid }, set: { _ in provider = .hybrid }))
                    Divider()
                    Toggle("Ollama \(ollamaModel) · локально, бесплатно", isOn: Binding(
                        get: { provider == .ollama }, set: { _ in provider = .ollama }))
                    Toggle("Local · свой движок, бесплатно", isOn: Binding(
                        get: { provider == .local }, set: { _ in provider = .local }))
                } label: {
                    Label(title, systemImage: provider == .claude || provider == .hybrid ? "cloud" : "desktopcomputer")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("Кто отвечает; разговор остаётся при переключении")
                Spacer()
            }
            .font(.caption)
            .padding(.horizontal, 12).padding(.top, 4)
            ScrollViewReader { proxy in
                ScrollView {
                    ChatTranscript(model: model).padding(12)
                }
                .onChange(of: model.rows.count) {
                    if let last = model.rows.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            if let progress = model.progress {
                Text(progress).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12)
            }
            if let notice = model.notice {
                Text(notice).font(.callout).foregroundStyle(.secondary).padding(.horizontal, 12)
            }
            if let error = model.error {
                Text(error).font(.callout).foregroundStyle(.red).padding(.horizontal, 12)
            }
            Divider()
            HStack(alignment: .bottom, spacing: 8) {
                TextField("Сообщение помощнику", text: $model.draft, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .onSubmit(send)
                if model.busy {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Отправить", systemImage: "paperplane.fill", action: send)
                        .labelStyle(.iconOnly)
                        .disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .padding(10)
        }
    }

    private func send() { Task { await model.send() } }
}

/// The conversation as the chat shows it, without scrolling, so it also draws off screen.
struct ChatTranscript: View {
    let model: ChatModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if model.rows.isEmpty {
                Text("Скажите, что сделать: «сделай крыло с хордой 30 см», «вырежи в бруске отверстие 5 мм», «продуй и сравни с прошлым прогоном», «что значит сглаживание?»")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.rows) { row in
                view(of: row).id(row.id)
            }
        }
    }

    @ViewBuilder private func view(of row: ChatModel.Row) -> some View {
        switch row {
        case .user(_, let text):
            Text(text)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Color.accentColor.opacity(0.15), in: .rect(cornerRadius: 10))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .textSelection(.enabled)
        case .assistant(_, let text):
            Text((try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(text))
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
        case .cost(_, let text):
            Text(text).font(.caption2).foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .tool(_, let name):
            Label(name, systemImage: "wrench.and.screwdriver")
                .font(.caption).foregroundStyle(.secondary)
        case .chip(let chip):
            HStack(spacing: 6) {
                Text(model.label(of: chip))
                    .strikethrough(chip.undone)
                    .foregroundStyle(chip.undone ? .secondary : .primary)
                Spacer(minLength: 4)
                Button("Отменить") { model.undo(chip) }
                    .controlSize(.small)
                    .disabled(chip.undone)
            }
            .font(.callout)
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))
        }
    }
}
