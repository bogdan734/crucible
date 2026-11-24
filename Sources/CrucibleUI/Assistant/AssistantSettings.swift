import CrucibleAssistant
import SwiftUI

/// Where the chat's answers come from: Claude over the API (paid), Haiku and Opus together (paid, the dear one only where the cheap one
/// is not enough), a model on this Mac under Ollama (free), or Local's own node on this Mac (free).
public enum AssistantProvider: String, CaseIterable, Identifiable, Sendable {
    case claude, hybrid, ollama, local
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
    public static let defaultOpusModel = "claude-opus-5-5"

    @AppStorage(Self.providerKey) private var provider = AssistantProvider.claude
    @AppStorage(Self.modelKey) private var model = ClaudeProvider.defaultModel
    @AppStorage(Self.ollamaModelKey) private var ollamaModel = OllamaProvider.defaultModel
    @AppStorage(Self.localAddressKey) private var localAddress = ""
    @AppStorage(Self.opusModelKey) private var opusModel = AssistantSettings.defaultOpusModel
    @AppStorage(Self.opusPolicyKey) private var opusPolicy = OpusPolicy.whenNeeded
    @AppStorage(Self.hybridLocalKey) private var hybridLocal = false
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
                }
                Text("Переключать можно по ходу разговора: он остаётся, отвечает уже другая модель.")
                    .font(.caption).foregroundStyle(.secondary)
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
        .frame(width: 480, height: 620)
        .task { installed = await OllamaProvider.installed() }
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
