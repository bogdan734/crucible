import CrucibleAssistant
import CrucibleAudio
import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Observation

/// The chat beside a project: what it shows, and sending through whichever provider the settings name.
@MainActor @Observable
public final class ChatModel {
    public enum Row: Identifiable, Equatable {
        case user(id: UUID, text: String, images: [ChatImage])
        case assistant(id: UUID, text: String)
        /// A tool the assistant called.
        case tool(id: String, name: String)
        case chip(EditChip)
        /// Who answered a message of the person's and what it cost, under its last row.
        case cost(id: UUID, text: String)

        public var id: String {
            switch self {
            case .user(let id, _, _), .assistant(let id, _): id.uuidString
            case .cost(let id, _): "cost-" + id.uuidString
            case .tool(let id, _): "tool-" + id
            case .chip(let chip): "chip-" + chip.id.uuidString
            }
        }
    }

    /// What this chat has spent on Claude by list price, every provider the settings build for it counting into it.
    public nonisolated let meter = SpendMeter()

    /// A picture on its way with the next message, such as a drawing of a part to build.
    public struct Attachment: Identifiable, Equatable, Sendable {
        public let id = UUID()
        public let name: String
        public let image: ChatImage
    }

    /// The most pictures that go with one message: each is read by the model and paid for.
    public static let mostAttachments = 6
    /// What is sent when only pictures were given.
    static let drawingRequest = "Построй деталь по приложенному чертежу."

    public var draft = ""
    public private(set) var attachments: [Attachment] = []
    public private(set) var error: String?
    /// The words under each message of the person's that cost something, by the message.
    private var costs: [UUID: String] = [:]
    private var session: AssistantSession?
    private let store: ProjectStore
    private let runner: ToolBox.Runner?
    private let library: PartLibrary?
    /// Draws CAD parts with FreeCAD; nil where it is not installed, and then the chat has no CAD tools.
    private let cad: CADPartBuilder?
    /// The loudspeaker an engine's sound is played through.
    private let speaker = EnginePlayer()
    /// The provider to send with now, or nil when it is not set up (no key).
    private let makeProvider: @Sendable (SpendMeter) -> (any LLMProvider)?
    private var preparing = false
    private var presenter: ParameterPresenter { ParameterPresenter(lang: .ru) }

    public init(
        store: ProjectStore, runner: ToolBox.Runner?, library: PartLibrary?,
        cad: CADPartBuilder? = CADEngine.isAvailable() ? CADPartBuilder() : nil,
        makeProvider: @escaping @Sendable (SpendMeter) -> (any LLMProvider)?
    ) {
        self.store = store
        self.runner = runner
        self.library = library
        self.cad = cad
        self.makeProvider = makeProvider
    }

    public var busy: Bool { session?.busy ?? false }
    public var notice: String? { session?.notice }
    /// What the tool under way says it is doing, such as which part it builds.
    public var progress: String? { session?.progress }

    /// The conversation as the chat shows it: the person's and the assistant's words, the tools it called, and each
    /// change it made right after the call that made it.
    public var rows: [Row] {
        guard let session else { return [] }
        var rows: [Row] = []
        var turn: UUID?
        for (index, message) in session.conversation.messages.enumerated() {
            switch message.role {
            case .user:
                if let turn, let cost = costs[turn] { rows.append(.cost(id: turn, text: cost)) }
                turn = message.id
                rows.append(.user(id: message.id, text: message.text, images: message.images))
            case .assistant:
                if !message.text.isEmpty { rows.append(.assistant(id: message.id, text: message.text)) }
                rows += message.calls.map { .tool(id: $0.id, name: $0.name) }
            case .tool, .system:
                break
            }
            rows += session.chips.filter { $0.at == index + 1 }.map(Row.chip)
        }
        if let turn, let cost = costs[turn] { rows.append(.cost(id: turn, text: cost)) }
        return rows
    }

    /// Puts the pictures of `files` (an image, or the first pages of a PDF) with the next message; a file that cannot be read is told
    /// about and the others still go.
    public func attach(_ files: [URL]) {
        error = nil
        for file in files {
            do {
                let images = try DrawingPicture.images(from: file)
                for (page, image) in images.enumerated() {
                    guard attachments.count < Self.mostAttachments else {
                        error = "К одному сообщению не больше \(Self.mostAttachments) картинок"
                        return
                    }
                    let name = images.count > 1 ? "\(file.lastPathComponent), стр. \(page + 1)" : file.lastPathComponent
                    attachments.append(Attachment(name: name, image: image))
                }
            } catch {
                self.error = "\(error)"
            }
        }
    }

    public func detach(_ id: UUID) { attachments.removeAll { $0.id == id } }

    public func send() async {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !attachments.isEmpty, !busy, !preparing else { return }
        // Reading the key can make macOS ask the person for access, and the call waits for the answer: away from the main
        // thread, so that the window does not look frozen while the question is open.
        preparing = true
        let meter = self.meter
        let provider = await Task.detached(priority: .userInitiated) { [makeProvider] in makeProvider(meter) }.value
        preparing = false
        guard let provider else {
            error = Self.missingProviderMessage()
            return
        }
        let session = session ?? newSession(provider: provider)
        session.provider = provider
        self.session = session
        let pictures = attachments
        draft = ""
        attachments = []
        error = nil
        let spentBefore = meter.dollars()
        do {
            try await session.send(text.isEmpty ? Self.drawingRequest : text, images: pictures.map(\.image))
        } catch {
            // Nothing was sent to a model that cannot look at pictures: the words and the pictures stay for another model.
            if case AssistantSession.Failure.noVision = error {
                draft = text
                attachments = pictures
            }
            self.error = Self.describe(error)
        }
        let spent = meter.dollars() - spentBefore
        if spent > 0, let turn = session.conversation.messages.last(where: { $0.role == .user })?.id {
            // Each message gets a provider of its own, so what the ladder answered is this message's.
            let tiers = (provider as? RoutedProvider)?.answers ?? (provider as? ClaudeProvider).map { [$0.model] } ?? []
            costs[turn] = Self.costLabel(models: tiers, dollars: spent)
        }
    }

    /// «Haiku → Opus · $0,0121»: who answered, in order, each once in a row, and what the message cost by list price. The ladder's
    /// tiers come by name, a single Claude model by its id.
    nonisolated static func costLabel(models: [String], dollars: Double) -> String {
        var named: [String] = []
        for model in models {
            let name = ClaudeProvider.choices.first { $0.id == model }.map { String($0.title.components(separatedBy: " ·")[0]) } ?? model.prefix(1).uppercased() + model.dropFirst()
            if named.last != name { named.append(name) }
        }
        let price = "$" + String(format: "%.4f", locale: Locale(identifier: "ru_RU"), dollars)
        return named.isEmpty ? price : named.joined(separator: " → ") + " · " + price
    }

    /// The tools measure with a probe of their own on the GPU; where there is none they say so and the rest works.
    private func newSession(provider: any LLMProvider) -> AssistantSession {
        let tools = ToolBox(
            store: store, presets: ShapePresets.all, library: library, runner: runner, scene: try? SceneProbe(),
            cell: { [weak self] body, fidelity in self?.cellSize(of: body, at: fidelity) }, cad: cad, speaker: speaker, profile: Self.toolProfile())
        return AssistantSession(provider: provider, tools: tools)
    }

    /// The edge of one flow-grid cell in metres around a body with this box, as a run at this fidelity will have it;
    /// nil when the project has no tunnel.
    public func cellSize(of body: AABB, at fidelity: Fidelity) -> Double? {
        let graph = store.graph
        guard let tunnel = ShapePlacement.tunnel(in: graph), case .choice(let name)? = graph.value(of: tunnel, key: "road", registry: store.registry),
            let road = RoadMode(rawValue: name), let cells = TunnelSizing.defaultCells[fidelity]
        else { return nil }
        return TunnelSizing.cellSize(body: body, cells: cells, road: road)
    }

    public func undo(_ chip: EditChip) {
        do {
            try session?.undo(chip)
        } catch {
            self.error = "Не отменилось: \(error)"
        }
    }

    /// `Длина: 1 м → 2 м` for a parameter, `Добавлено: Колесо` for a component, the call's own note for a big change.
    public func label(of chip: EditChip) -> String {
        let edit = chip.edit
        if let note = edit.note { return note }
        let component = store.graph.components[edit.component]
        let name = component?.name ?? edit.component.raw
        if let key = edit.key, let component, let parameter = store.graph.parameter(key, of: component, registry: store.registry) {
            let before = edit.before.map { presenter.text($0, in: parameter.domain) } ?? "—"
            let after = edit.after.map { presenter.text($0, in: parameter.domain) } ?? "—"
            return "\(presenter.title(of: parameter)): \(before) → \(after)"
        }
        switch edit.inverse {
        case .remove: return "Добавлено: \(name)"
        case .add: return "Убрано: \(name)"
        case .replace: return "Заменено: \(name)"
        case .move: return "Перенесено: \(name)"
        default: return "Изменено: \(name)"
        }
    }

    /// What the settings name, else what the person's `.env` names in `CRUCIBLE_PROVIDER`; when nothing is named, Claude if its key is in
    /// the environment or `.env`, else the first free service whose key is there, else Claude. With the service when it is one. The
    /// keychain is not read here: this is asked each time the panel is drawn.
    nonisolated static func choice(
        defaults: UserDefaults = .standard, environment: [String: String] = ProcessInfo.processInfo.environment, files: [URL] = DotEnv.locations()
    ) -> (provider: AssistantProvider, service: ModelService?) {
        if let raw = defaults.string(forKey: AssistantSettings.providerKey), let provider = AssistantProvider(rawValue: raw) {
            guard provider == .service else { return (provider, nil) }
            let id = defaults.string(forKey: AssistantSettings.serviceKey) ?? AssistantSettings.defaultService
            return id == ModelServices.customID ? (.custom, nil) : (provider, ModelServices.named(id))
        }
        guard let name = DotEnv.value("CRUCIBLE_PROVIDER", environment: environment, files: files) else {
            if DotEnv.value("ANTHROPIC_API_KEY", environment: environment, files: files) != nil { return (.claude, nil) }
            let keyed = ModelServices.all.first { ModelServices.key(for: $0, environment: environment, files: files, keychain: { _ in nil }) != nil }
            return keyed.map { (.service, $0) } ?? (.claude, nil)
        }
        if let service = ModelServices.named(name) { return (.service, service) }
        return (AssistantProvider(rawValue: name) ?? .claude, nil)
    }

    /// The provider the settings name now: Claude with the key from `.env` or the keychain, a local Ollama model, Local's node, a
    /// free service with the person's key, or their own API; nil when it needs something that is not there.
    public nonisolated static func fromSettings(meter: SpendMeter = SpendMeter()) -> (any LLMProvider)? {
        let defaults = UserDefaults.standard
        func setting(_ key: String) -> String? { defaults.string(forKey: key).flatMap { $0.isEmpty ? nil : $0 } }
        let (provider, service) = choice(defaults: defaults)
        switch provider {
        case .ollama:
            let host = DotEnv.value("OLLAMA_HOST").flatMap { URL(string: $0) } ?? OllamaProvider.defaultAddress
            return OllamaProvider(model: setting(AssistantSettings.ollamaModelKey) ?? DotEnv.value("OLLAMA_MODEL") ?? OllamaProvider.defaultModel, address: host)
        case .local:
            let address = URL(string: defaults.string(forKey: AssistantSettings.localAddressKey) ?? "") ?? DotEnv.value("LOCAL_ADDRESS").flatMap { URL(string: $0) }
            return LocalProvider(address: address ?? LocalProvider.defaultAddress, constrainCalls: true)
        case .hybrid:
            guard let key = ModelServices.anthropicKey(), !key.isEmpty else { return nil }
            return hybrid(key: key, defaults: defaults, meter: meter)
        case .service:
            return service.flatMap { ModelServices.provider(for: $0, model: setting(AssistantSettings.serviceModelKey)) }
        case .custom:
            return ModelServices.custom()
        case .claude:
            guard let key = ModelServices.anthropicKey(), !key.isEmpty else { return nil }
            let model = setting(AssistantSettings.modelKey) ?? ClaudeProvider.defaultModel
            return ClaudeProvider(model: model, key: key, onUsage: { meter.add($0, model: model) })
        }
    }

    /// What to tell the person when the provider they chose cannot start for want of a key or an address.
    nonisolated static func missingProviderMessage(
        defaults: UserDefaults = .standard, environment: [String: String] = ProcessInfo.processInfo.environment, files: [URL] = DotEnv.locations()
    ) -> String {
        let (provider, service) = choice(defaults: defaults, environment: environment, files: files)
        switch provider {
        case .service:
            guard let key = service?.keyName else { return "Выберите сервис: Crucible → Настройки → Помощник" }
            return "Нужен ключ \(key): положите его в файл .env или в Настройки → Помощник"
        case .custom:
            return "Не заданы CRUCIBLE_OPENAI_BASE_URL и CRUCIBLE_OPENAI_MODEL в файле .env"
        default:
            return "Нужен ключ Claude API: Crucible → Настройки (или ANTHROPIC_API_KEY в файле .env)"
        }
    }

    /// The tools the model is offered: the person's `CRUCIBLE_TOOLS`, else the core for a model with a small window (on this Mac, a free
    /// tier) and all of them for the rest.
    nonisolated static func toolProfile(
        defaults: UserDefaults = .standard, environment: [String: String] = ProcessInfo.processInfo.environment, files: [URL] = DotEnv.locations()
    ) -> ToolProfile {
        let (provider, service) = choice(defaults: defaults, environment: environment, files: files)
        let suited: ToolProfile
        switch provider {
        case .ollama, .local: suited = .core
        case .service: suited = service?.profile ?? .all
        default: suited = .all
        }
        return DotEnv.value("CRUCIBLE_TOOLS", environment: environment, files: files).flatMap(ToolProfile.init(rawValue:)) ?? suited
    }

    /// Haiku and Opus on one key, Opus as far as the policy in `defaults` lets it be used, and, when it is switched on, Local's node
    /// first for the commands that set one number; Haiku sorts each request, and Opus writes the worksheets of the calculations.
    public nonisolated static func hybrid(key: String, defaults: UserDefaults, meter: SpendMeter = SpendMeter()) -> RoutedProvider {
        let cheapModel = ClaudeProvider.defaultModel, chosen = defaults.string(forKey: AssistantSettings.opusModelKey) ?? ""
        let strongModel = chosen.isEmpty ? AssistantSettings.defaultOpusModel : chosen
        let cheap = ClaudeProvider(model: cheapModel, key: key, onUsage: { meter.add($0, model: cheapModel) })
        let strong = ClaudeProvider(model: strongModel, key: key, onUsage: { meter.add($0, model: strongModel) })
        var tiers = [Tier(name: "haiku", provider: cheap, rank: 1), Tier(name: "opus", provider: strong, rank: 2)]
        if defaults.bool(forKey: AssistantSettings.hybridLocalKey) {
            let address = URL(string: defaults.string(forKey: AssistantSettings.localAddressKey) ?? "") ?? LocalProvider.defaultAddress
            tiers.append(Tier(name: "local", provider: LocalProvider(address: address, constrainCalls: true), rank: 0, starts: [.edit1], strict: true))
        }
        let policy = OpusPolicy(rawValue: defaults.string(forKey: AssistantSettings.opusPolicyKey) ?? "") ?? .whenNeeded
        return RoutedProvider(tiers: tiers, policy: policy, sheetWriter: strong, classify: RequestKind.classifier(by: cheap))
    }

    private static func describe(_ error: any Error) -> String {
        switch error {
        case AssistantSession.Failure.noVision(let name): "Модель «\(name)» не видит картинки: выберите Claude в меню над чатом"
        case ClaudeProvider.Failure.http(401, _): "Ключ Claude API не подошёл"
        case ClaudeProvider.Failure.http(429, _): "Слишком много запросов к Claude, подождите минуту"
        case ClaudeProvider.Failure.http(let status, _) where status >= 500: "Claude сейчас перегружен (\(status)), попробуйте ещё раз"
        case ClaudeProvider.Failure.http(let status, let message): "Ошибка Claude API \(status): \(message)"
        case ClaudeProvider.Failure.refused(let category): "Claude отказался отвечать" + (category.map { " (\($0))" } ?? "")
        case ClaudeProvider.Failure.cutOff: "Ответ обрезан на полуслове, попробуйте ещё раз"
        case ClaudeProvider.Failure.stream(let message): "Поток оборвался: \(message)"
        case OllamaProvider.Failure.notRunning: "Ollama не запущен: откройте приложение Ollama"
        case OllamaProvider.Failure.http(let status, let message): "Ollama ответил \(status): \(message)"
        case OllamaProvider.Failure.cutOff: "Ответ обрезан на полуслове, попробуйте ещё раз"
        case OllamaProvider.Failure.stream(let message): "Ollama оборвал ответ: \(message)"
        case LocalProvider.Failure.notRunning: "Узел Local не отвечает: запустите его и проверьте адрес в настройках"
        case LocalProvider.Failure.http(let status, let message): "Узел Local ответил \(status): \(message)"
        case LocalProvider.Failure.cutOff: "Ответ обрезан на полуслове, попробуйте ещё раз"
        case LocalProvider.Failure.stopped(let reason): "Узел Local оборвал ответ (\(reason)): попробуйте сказать иначе"
        case LocalProvider.Failure.badAnswer(let message): "Узел Local ответил непонятно: \(message)"
        case OpenAICompatibleProvider.Failure.http(401, _), OpenAICompatibleProvider.Failure.http(403, _): "Сервис не принял ключ: проверьте его в .env или в настройках"
        case OpenAICompatibleProvider.Failure.http(429, _): "Лимит бесплатного уровня: подождите минуту или выберите другую модель"
        case OpenAICompatibleProvider.Failure.http(let status, let message): "Ошибка сервиса \(status): \(message)"
        case OpenAICompatibleProvider.Failure.noTools(let model): "Модель «\(model)» не умеет вызывать инструменты: выберите другую (список — `crucible models <сервис>`)"
        case OpenAICompatibleProvider.Failure.cutOff: "Ответ обрезан на полуслове, попробуйте ещё раз"
        case OpenAICompatibleProvider.Failure.stream(let message): "Поток оборвался: \(message)"
        case OpenAICompatibleProvider.Failure.notRunning(let address): "Сервис не отвечает: \(address)"
        case let error as URLError: "Нет связи: \(error.localizedDescription)"
        default: "\(error)"
        }
    }
}
