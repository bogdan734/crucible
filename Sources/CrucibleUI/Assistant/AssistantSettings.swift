import AppKit
import CrucibleAssistant
import SwiftUI

/// Where the chat's answers come from: Claude over the API (paid), Haiku and Opus together (paid, the dear one only where the cheap one
/// is not enough), a model on this Mac under Ollama (free), Local's own node on this Mac (free), a free tier of one of the services of
/// `ModelServices` with the person's own key, or an API of the person's own.
public enum AssistantProvider: String, CaseIterable, Identifiable, Sendable {
    case claude, hybrid, ollama, local, service, custom
    public var id: String { rawValue }
}

/// Settings of the chat: the provider, Claude's model and API key (the key stays in the macOS keychain), the
/// local model, and the address of Local's node.
public struct AssistantSettings: View {
    public static let providerKey = "assistantProvider"
    public static let modelKey = "assistantModel"
    public static let ollamaModelKey = "assistantOllamaModel"
    public static let localAddressKey = "assistantLocalAddress"
    public static let opusModelKey = "assistantOpusModel"
    public static let opusPolicyKey = "assistantOpusPolicy"
    public static let hybridLocalKey = "assistantHybridLocal"
    public static let serviceKey = "assistantService"
    /// The service shown, and used, until the person picks another.
    public static let defaultService = "openrouter"
    public static let serviceModelKey = "assistantServiceModel"
    public static let defaultOpusModel = "claude-opus-5-5"

    @AppStorage(Self.providerKey) private var provider = ChatModel.choice().provider
    @AppStorage(Self.modelKey) private var model = ClaudeProvider.defaultModel
    @AppStorage(Self.ollamaModelKey) private var ollamaModel = OllamaProvider.defaultModel
    @AppStorage(Self.localAddressKey) private var localAddress = ""
    @AppStorage(Self.opusModelKey) private var opusModel = AssistantSettings.defaultOpusModel
    @AppStorage(Self.opusPolicyKey) private var opusPolicy = OpusPolicy.whenNeeded
    @AppStorage(Self.hybridLocalKey) private var hybridLocal = false
    @AppStorage(Self.serviceKey) private var service = ChatModel.choice().service?.id ?? AssistantSettings.defaultService
    @AppStorage(Self.serviceModelKey) private var serviceModel = ""
    @State private var serviceKeyText = ""
    @State private var serviceKeyVersion = 0
    @State private var installed: [String] = []
    @State private var key = ""
    @State private var saved = Keychain.read(Keychain.anthropic) != nil
    @State private var problem: String?

    public init() {}

    public var body: some View {
        Form {
            Section("Помощник в чате") {
                Picker("Отвечает", selection: $provider) {
                    Text("Claude API (платно)").tag(AssistantProvider.claude)
                    Text("Авто: Haiku, Opus по необходимости (платно)").tag(AssistantProvider.hybrid)
                    Text("Ollama на этом Mac (бесплатно)").tag(AssistantProvider.ollama)
                    Text("Local на этом Mac, свой движок (бесплатно)").tag(AssistantProvider.local)
                    Text("Бесплатные и свои API (OpenRouter, Gemini, Groq…)").tag(AssistantProvider.service)
                }
                Text("Переключать можно по ходу разговора: он остаётся, отвечает уже другая модель.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Бесплатные и свои API") {
                Picker("Сервис", selection: $service) {
                    ForEach(ModelServices.all) { Text($0.title).tag($0.id) }
                    Text("Свой API (OpenAI-совместимый)").tag(ModelServices.customID)
                }
                serviceFields
            }
            Section("Ollama") {
                if installed.isEmpty {
                    TextField("Модель", text: $ollamaModel, prompt: Text(OllamaProvider.defaultModel))
                    Text("Ollama не отвечает: запустите приложение Ollama и скачайте модель с поддержкой инструментов, например `ollama pull qwen2.5`.")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Picker("Модель", selection: $ollamaModel) {
                        ForEach(installed, id: \.self) { Text($0).tag($0) }
                    }
                }
                Text("Вызывать инструменты умеют не все модели; насколько хорошо — показывает `crucible assistant-eval --provider ollama --model …`.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Local") {
                TextField("Адрес узла", text: $localAddress, prompt: Text(LocalProvider.defaultAddress.absoluteString))
                Text("Узел запускается отдельно (inference_server.py из репозитория Local). Насколько хорошо модель ведёт инструменты — показывает `crucible assistant-eval --provider local`.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Авто") {
                Picker("Opus", selection: $opusPolicy) {
                    Text("Никогда").tag(OpusPolicy.never)
                    Text("По необходимости").tag(OpusPolicy.whenNeeded)
                    Text("Всегда").tag(OpusPolicy.always)
                }
                TextField("Модель Opus", text: $opusModel, prompt: Text(AssistantSettings.defaultOpusModel))
                Toggle("Простые команды сначала узлу Local", isOn: $hybridLocal)
                Text("Haiku берёт запрос, Opus считает значения и формулы для расчётов и подхватывает, когда Haiku не справляется (две ошибки инструментов подряд, тот же вызов дважды, восемь шагов). Один ключ Claude на обе модели.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Claude") {
                TextField("Модель", text: $model, prompt: Text(ClaudeProvider.defaultModel))
                SecureField(
                    "Ключ API", text: $key,
                    prompt: Text(saved ? "сохранён; введите новый, чтобы заменить" : "sk-ant-…"))
                HStack {
                    Button("Сохранить ключ", action: save).disabled(key.isEmpty)
                    if saved {
                        Button("Удалить ключ", role: .destructive) {
                            Keychain.delete(Keychain.anthropic)
                            saved = false
                        }
                    }
                }
                if let problem { Text(problem).foregroundStyle(.red) }
                Text("Ключ лежит в Связке ключей macOS. Каждое сообщение — платный запрос к Anthropic по этому ключу.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        // A grouped form does not size its window to its content: without a height the key's button sat on the edge.
        .frame(width: 480, height: 820)
        // A model named for one service means nothing to another.
        .onChange(of: service) { serviceModel = "" }
        .task { installed = await OllamaProvider.installed(at: DotEnv.value("OLLAMA_HOST").flatMap { URL(string: $0) } ?? OllamaProvider.defaultAddress) }
    }

    /// What the chosen service needs: where its key is, a field for it, the model, and where its key is made.
    @ViewBuilder private var serviceFields: some View {
        if let chosen = ModelServices.named(service), let keyName = chosen.keyName {
            let found = ModelServices.key(for: chosen) != nil
            let _ = serviceKeyVersion
            TextField("Модель", text: $serviceModel, prompt: Text(ModelServices.model(for: chosen)))
            SecureField("Ключ \(keyName)", text: $serviceKeyText, prompt: Text(found ? "ключ есть; введите новый, чтобы заменить" : "вставьте ключ"))
            HStack {
                Button("Сохранить ключ") {
                    try? Keychain.save(serviceKeyText.trimmingCharacters(in: .whitespacesAndNewlines), as: "service-" + chosen.id)
                    serviceKeyText = ""
                    serviceKeyVersion += 1
                }
                .disabled(serviceKeyText.isEmpty)
                if let link = URL(string: chosen.signup) { Link("Где взять ключ", destination: link) }
            }
            Text(chosen.free + ". Ключ можно положить и в файл .env (\(keyName)=…): он главнее Связки ключей.")
                .font(.caption).foregroundStyle(.secondary)
        } else {
            Text("Адрес, модель и, если нужен, ключ — в файле .env: CRUCIBLE_OPENAI_BASE_URL, CRUCIBLE_OPENAI_MODEL, CRUCIBLE_OPENAI_API_KEY (LM Studio, vLLM, свой шлюз).")
                .font(.caption).foregroundStyle(.secondary)
        }
        Button("Открыть файл .env", systemImage: "doc.badge.gearshape") {
            if let file = try? DotEnv.createUserFile() { NSWorkspace.shared.activateFileViewerSelecting([file]) }
        }
        Text("Свой файл .env у каждого пользователя: в нём ключи и выбор модели, в репозиторий он не попадает. Пример — .env.example.")
            .font(.caption).foregroundStyle(.secondary)
    }

    private func save() {
        do {
            try Keychain.save(key.trimmingCharacters(in: .whitespacesAndNewlines), as: Keychain.anthropic)
            key = ""
            saved = true
            problem = nil
        } catch {
            problem = "Связка ключей не приняла ключ (\(error.status))"
        }
    }
}
