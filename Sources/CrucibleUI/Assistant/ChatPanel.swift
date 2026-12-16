import AppKit
import CrucibleAssistant
import SwiftUI

/// The chat beside the 3D view: the conversation, each change with a button to take it back, and the input.
struct ChatPanel: View {
    @Bindable var model: ChatModel
    // With nothing chosen in the settings, the person's `.env` says who answers, and the menu shows that.
    @AppStorage(AssistantSettings.providerKey) private var provider = ChatModel.choice().provider
    @AppStorage(AssistantSettings.modelKey) private var claudeModel = ClaudeProvider.defaultModel
    @AppStorage(AssistantSettings.ollamaModelKey) private var ollamaModel = OllamaProvider.defaultModel
    @AppStorage(AssistantSettings.serviceKey) private var service = ChatModel.choice().service?.id ?? AssistantSettings.defaultService

    /// The name of who answers, on the panel's menu.
    static func title(_ chosen: (provider: AssistantProvider, service: ModelService?), claudeModel: String) -> String {
        switch chosen.provider {
        case .claude: "Claude \(ClaudeProvider.choices.first { $0.id == claudeModel }?.title.components(separatedBy: " · ")[0] ?? claudeModel)"
        case .hybrid: "Авто · Haiku + Opus"
        case .ollama: "Ollama · локально"
        case .local: "Local · свой движок"
        case .service: chosen.service?.title ?? "Бесплатные и свои API"
        case .custom: "Свой API"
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
                    Divider()
                    Menu("Бесплатные и свои API") {
                        ForEach(ModelServices.all) { item in
                            Toggle(item.title, isOn: Binding(
                                get: { provider == .service && service == item.id },
                                set: { _ in
                                    provider = .service
                                    service = item.id
                                }))
                        }
                        Toggle("Свой API (из файла .env)", isOn: Binding(get: { provider == .custom }, set: { _ in provider = .custom }))
                    }
                } label: {
                    Label(
                        Self.title((provider, ModelServices.named(service)), claudeModel: claudeModel),
                        systemImage: provider == .ollama || provider == .local ? "desktopcomputer" : "cloud")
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
            if !model.attachments.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(model.attachments) { attachment in
                            AttachmentThumbnail(attachment: attachment) { model.detach(attachment.id) }
                        }
                    }
                    .padding(.horizontal, 10).padding(.top, 8)
                }
            }
            HStack(alignment: .bottom, spacing: 8) {
                Button("Приложить чертёж или фото", systemImage: "paperclip", action: choose)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Картинка или PDF: чертёж детали, который помощник прочитает и построит")
                TextField("Сообщение помощнику", text: $model.draft, axis: .vertical)
                    .lineLimit(1...6)
                    .textFieldStyle(.plain)
                    .onSubmit(send)
                if model.busy {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Отправить", systemImage: "paperplane.fill", action: send)
                        .labelStyle(.iconOnly)
                        .disabled(model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && model.attachments.isEmpty)
                        .keyboardShortcut(.return, modifiers: .command)
                }
            }
            .padding(10)
        }
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            for provider in providers {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url { Task { @MainActor in model.attach([url]) } }
                }
            }
            return true
        }
    }

    private func send() { Task { await model.send() } }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .pdf]
        panel.allowsMultipleSelection = true
        if panel.runModal() == .OK { model.attach(panel.urls) }
    }
}

/// A picture waiting to go with the message, with a button that takes it off.
struct AttachmentThumbnail: View {
    let attachment: ChatModel.Attachment
    let remove: () -> Void

    var body: some View {
        ChatThumbnail(image: attachment.image, height: 56)
            .help(attachment.name)
            .overlay(alignment: .topTrailing) {
                Button("Убрать", systemImage: "xmark.circle.fill", action: remove)
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .padding(2)
            }
    }
}

/// A picture of the chat drawn at a height, or nothing where its bytes are not an image.
struct ChatThumbnail: View {
    let image: ChatImage
    let height: CGFloat

    var body: some View {
        if let picture = NSImage(data: image.data) {
            Image(nsImage: picture)
                .resizable()
                .scaledToFit()
                .frame(height: height)
                .background(.white)
                .clipShape(.rect(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(.separator))
        }
    }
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
        case .user(_, let text, let images):
            VStack(alignment: .trailing, spacing: 6) {
                if !images.isEmpty {
                    HStack {
                        ForEach(images.indices, id: \.self) { ChatThumbnail(image: images[$0], height: 64) }
                    }
                }
                Text(text).textSelection(.enabled)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Color.accentColor.opacity(0.15), in: .rect(cornerRadius: 10))
            .frame(maxWidth: .infinity, alignment: .trailing)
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
