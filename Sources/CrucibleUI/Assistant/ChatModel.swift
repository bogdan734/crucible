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
            error = "Нужен ключ Claude API: Crucible → Настройки"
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
            cell: { [weak self] body, fidelity in self?.cellSize(of: body, at: fidelity) }, cad: cad, speaker: speaker)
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

    /// The provider the settings name now: Claude with the key from the keychain, a local Ollama model, or Local's
    /// node; nil when Claude is chosen and there is no key.
    public nonisolated static func fromSettings(meter: SpendMeter = SpendMeter()) -> (any LLMProvider)? {
        let defaults = UserDefaults.standard
        switch AssistantProvider(rawValue: defaults.string(forKey: AssistantSettings.providerKey) ?? "") {
        case .ollama:
            let model = defaults.string(forKey: AssistantSettings.ollamaModelKey) ?? ""
            return OllamaProvider(model: model.isEmpty ? OllamaProvider.defaultModel : model)
        case .local:
            let address = URL(string: defaults.string(forKey: AssistantSettings.localAddressKey) ?? "")
            return LocalProvider(address: address ?? LocalProvider.defaultAddress, constrainCalls: true)
        case .hybrid:
            guard let key = Keychain.read(Keychain.anthropic), !key.isEmpty else { return nil }
            return hybrid(key: key, defaults: defaults, meter: meter)
        case .claude, nil:
            guard let key = Keychain.read(Keychain.anthropic), !key.isEmpty else { return nil }
            let chosen = defaults.string(forKey: AssistantSettings.modelKey) ?? ""
            let model = chosen.isEmpty ? ClaudeProvider.defaultModel : chosen
            return ClaudeProvider(model: model, key: key, onUsage: { meter.add($0, model: model) })
        }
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
        case let error as URLError: "Нет связи: \(error.localizedDescription)"
        default: "\(error)"
        }
    }
}
