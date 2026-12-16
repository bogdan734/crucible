import Foundation

/// A service that serves models over the OpenAI chat-completions protocol and is free to start with, or runs on this Mac, or is the
/// person's own. Each person's key for it lives in their `.env` (or in the keychain), never in the repository.
public struct ModelService: Identifiable, Sendable, Equatable {
    public let id: String
    public let title: String
    /// The API root that `chat/completions` and `models` go under.
    public let base: URL
    /// The setting that holds its key; nil for a service on this Mac, which needs none.
    public let keyName: String?
    /// Where a key is made.
    public let signup: String
    /// The model used when none is named; the list of the service is the truth, see `ModelServices.list`.
    public let defaultModel: String
    /// What is free and where it stops, as the service says it (not measured here).
    public let free: String
    public let headers: [String: String]
    /// Each tool result has to carry the tool's name too.
    public let toolNames: Bool
    /// How many of the tools a free window of this service takes.
    public let profile: ToolProfile

    /// The setting that names the model for this service alone.
    public var modelName: String { id.uppercased() + "_MODEL" }
}

/// The services, the keys they need and the models they offer, and how a person's `.env` turns them on.
public enum ModelServices {
    /// A service of the person's own (LM Studio, vLLM, a company gateway): anything that speaks the protocol.
    public static let customID = "custom"

    public static let all: [ModelService] = [
        ModelService(
            id: "openrouter", title: "OpenRouter · бесплатные модели", base: URL(string: "https://openrouter.ai/api/v1")!, keyName: "OPENROUTER_API_KEY",
            signup: "https://openrouter.ai/keys", defaultModel: "openrouter/free",
            free: "модели с ценой 0 (суффикс :free) с лимитами по запросам в минуту и в день; `openrouter/free` сам берёт одну из них",
            headers: ["X-Title": "Crucible"], toolNames: false, profile: .core),
        ModelService(
            id: "gemini", title: "Google Gemini · бесплатный уровень", base: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai")!,
            keyName: "GEMINI_API_KEY", signup: "https://aistudio.google.com/apikey", defaultModel: "gemini-2.5-flash",
            free: "бесплатный уровень Google AI Studio с лимитами по запросам и токенам в минуту и в день", headers: [:], toolNames: true, profile: .all),
        ModelService(
            id: "groq", title: "Groq · бесплатный уровень", base: URL(string: "https://api.groq.com/openai/v1")!, keyName: "GROQ_API_KEY",
            signup: "https://console.groq.com/keys", defaultModel: "llama-3.3-70b-versatile",
            free: "бесплатный уровень с лимитами по токенам в минуту: хватает ядра инструментов, не всех",
            headers: [:], toolNames: false, profile: .core),
        ModelService(
            id: "mistral", title: "Mistral · бесплатный план Experiment", base: URL(string: "https://api.mistral.ai/v1")!, keyName: "MISTRAL_API_KEY",
            signup: "https://console.mistral.ai/api-keys", defaultModel: "mistral-small-latest",
            free: "план Experiment без оплаты, лимиты по запросам и токенам", headers: [:], toolNames: true, profile: .all),
        ModelService(
            id: "cerebras", title: "Cerebras · бесплатный уровень", base: URL(string: "https://api.cerebras.ai/v1")!, keyName: "CEREBRAS_API_KEY",
            signup: "https://cloud.cerebras.ai", defaultModel: "gpt-oss-120b", free: "бесплатный уровень с дневными лимитами токенов",
            headers: [:], toolNames: false, profile: .core),
        ModelService(
            id: "github", title: "GitHub Models · бесплатно по токену GitHub", base: URL(string: "https://models.github.ai/inference")!, keyName: "GITHUB_TOKEN",
            signup: "https://github.com/settings/personal-access-tokens", defaultModel: "openai/gpt-4.1-mini",
            free: "бесплатно для опытов по токену GitHub с правом models:read, лимиты по запросам и размеру запроса", headers: [:], toolNames: false, profile: .core),
        ModelService(
            id: "nvidia", title: "NVIDIA build · бесплатные кредиты", base: URL(string: "https://integrate.api.nvidia.com/v1")!, keyName: "NVIDIA_API_KEY",
            signup: "https://build.nvidia.com", defaultModel: "meta/llama-3.3-70b-instruct", free: "кредиты для разработчиков по бесплатному ключу",
            headers: [:], toolNames: false, profile: .core),
        ModelService(
            id: "sambanova", title: "SambaNova · бесплатный уровень", base: URL(string: "https://api.sambanova.ai/v1")!, keyName: "SAMBANOVA_API_KEY",
            signup: "https://cloud.sambanova.ai", defaultModel: "gpt-oss-120b", free: "бесплатный уровень с лимитами по запросам в минуту",
            headers: [:], toolNames: false, profile: .core),
        ModelService(
            id: "huggingface", title: "Hugging Face · бесплатные кредиты", base: URL(string: "https://router.huggingface.co/v1")!, keyName: "HF_TOKEN",
            signup: "https://huggingface.co/settings/tokens", defaultModel: "zai-org/GLM-5.3-Flash",
            free: "небольшие ежемесячные кредиты на бесплатном аккаунте", headers: [:], toolNames: false, profile: .core),
    ]

    public static func named(_ id: String) -> ModelService? { all.first { $0.id == id } }

    /// The Anthropic key as this person has it: `ANTHROPIC_API_KEY` in the environment or `.env`, else the keychain.
    public static func anthropicKey(
        environment: [String: String] = ProcessInfo.processInfo.environment, files: [URL] = DotEnv.locations(),
        keychain: (String) -> String? = { Keychain.read($0) }
    ) -> String? {
        DotEnv.value("ANTHROPIC_API_KEY", environment: environment, files: files) ?? keychain(Keychain.anthropic)
    }

    /// The key of `service` as this person has it: the process's environment or `.env` first, then the keychain (the settings window
    /// keeps a key it is given there). Nil for a service that needs none, and when there is none.
    public static func key(
        for service: ModelService, environment: [String: String] = ProcessInfo.processInfo.environment, files: [URL] = DotEnv.locations(),
        keychain: (String) -> String? = { Keychain.read($0) }
    ) -> String? {
        guard let name = service.keyName else { return nil }
        return DotEnv.value(name, environment: environment, files: files) ?? keychain("service-" + service.id)
    }

    /// The model asked for `service`: its own setting, else the general one when this service is the chosen one, else its default.
    public static func model(
        for service: ModelService, environment: [String: String] = ProcessInfo.processInfo.environment, files: [URL] = DotEnv.locations()
    ) -> String {
        if let own = DotEnv.value(service.modelName, environment: environment, files: files) { return own }
        if DotEnv.value("CRUCIBLE_PROVIDER", environment: environment, files: files) == service.id,
            let general = DotEnv.value("CRUCIBLE_MODEL", environment: environment, files: files)
        {
            return general
        }
        return service.defaultModel
    }

    /// The provider for `service`, or nil when it needs a key and the person has none.
    public static func provider(
        for service: ModelService, model: String? = nil, environment: [String: String] = ProcessInfo.processInfo.environment,
        files: [URL] = DotEnv.locations(), keychain: (String) -> String? = { Keychain.read($0) }
    ) -> OpenAICompatibleProvider? {
        let key = key(for: service, environment: environment, files: files, keychain: keychain)
        if service.keyName != nil, key == nil { return nil }
        return OpenAICompatibleProvider(
            name: service.id, base: service.base, model: model ?? Self.model(for: service, environment: environment, files: files), key: key,
            headers: service.headers, toolNames: service.toolNames)
    }

    /// The provider of the person's own API from `CRUCIBLE_OPENAI_BASE_URL`, `CRUCIBLE_OPENAI_API_KEY` (if it needs one) and
    /// `CRUCIBLE_OPENAI_MODEL` (or `model`); nil when the address or the model is not set.
    public static func custom(
        model named: String? = nil, environment: [String: String] = ProcessInfo.processInfo.environment, files: [URL] = DotEnv.locations()
    ) -> OpenAICompatibleProvider? {
        guard let address = DotEnv.value("CRUCIBLE_OPENAI_BASE_URL", environment: environment, files: files).flatMap({ URL(string: $0) }),
            let model = named ?? DotEnv.value("CRUCIBLE_OPENAI_MODEL", environment: environment, files: files)
        else { return nil }
        return OpenAICompatibleProvider(
            name: customID, base: address, model: model, key: DotEnv.value("CRUCIBLE_OPENAI_API_KEY", environment: environment, files: files))
    }

    /// The tools to offer: the person's `CRUCIBLE_TOOLS` (`all` or `core`), else what suits the service.
    public static func profile(
        for service: ModelService?, environment: [String: String] = ProcessInfo.processInfo.environment, files: [URL] = DotEnv.locations()
    ) -> ToolProfile {
        DotEnv.value("CRUCIBLE_TOOLS", environment: environment, files: files).flatMap(ToolProfile.init(rawValue:)) ?? service?.profile ?? .all
    }

    /// The ids a service lists at `models`, with its key when it has one. A list that prices its models (OpenRouter's) gives only the
    /// ones that cost nothing and take tools.
    public static func list(of service: ModelService, key: String?) async throws -> [String] {
        var request = URLRequest(url: service.base.appending(path: "models"))
        request.timeoutInterval = 20
        if let key { request.setValue("Bearer \(key)", forHTTPHeaderField: "authorization") }
        let (data, response) = try await WebSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw OpenAICompatibleProvider.Failure.http(status: (response as? HTTPURLResponse)?.statusCode ?? 0, message: String(decoding: data, as: UTF8.self).prefix(200).description)
        }
        return models(in: data)
    }

    /// The model ids in a `models` reply (`{"data": [{"id": …}]}`, or a bare list); when the models carry prices, only the free ones
    /// that take tools.
    public static func models(in data: Data) -> [String] {
        guard let reply = try? JSONDecoder().decode(JSONValue.self, from: data) else { return [] }
        var items: [JSONValue] = []
        if case .array(let found)? = reply["data"] { items = found } else if case .array(let found) = reply { items = found }
        let priced = items.contains { $0["pricing"] != nil }
        return items.compactMap { item -> String? in
            guard let id = item["id"]?.string ?? item["name"]?.string else { return nil }
            guard priced else { return id }
            let pricing = item["pricing"]
            guard pricing?["prompt"]?.string == "0", pricing?["completion"]?.string == "0" else { return nil }
            if case .array(let supported)? = item["supported_parameters"], !supported.contains("tools") { return nil }
            return id
        }.sorted()
    }
}
