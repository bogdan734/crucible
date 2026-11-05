import CrucibleAssistant
import SwiftUI

/// Settings of the chat: Claude's model and API key; the key stays in the macOS keychain.
public struct AssistantSettings: View {
    public static let modelKey = "assistantModel"

    @AppStorage(Self.modelKey) private var model = ClaudeProvider.defaultModel
    @State private var key = ""
    @State private var saved = Keychain.read(Keychain.anthropic) != nil
    @State private var problem: String?

    public init() {}

    public var body: some View {
        Form {
            Section("Помощник в чате") {
                LabeledContent("Провайдер", value: "Claude API")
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
        .frame(width: 480)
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
