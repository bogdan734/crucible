import AppKit
import CrucibleAssistant
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import SwiftUI
import Testing

@testable import CrucibleUI

@MainActor @Suite struct ChatModelTests {
    private static let setLength = AssistantEvent.call(
        ToolCall(id: "c1", name: "set_parameter", arguments: ["component": "body", "key": "sizeX", "value": "2 m"]))

    private func chat(_ provider: ScriptedProvider?) throws -> (ProjectStore, ChatModel) {
        let store = ProjectStore(registry: ShapeKinds.registry)
        try store.apply(.add(Component(id: "body", kind: "box", name: "Кузов")), origin: .user)
        return (store, ChatModel(store: store, runner: nil, library: nil, makeProvider: { _ in provider }))
    }

    @Test func sendShowsWordsToolsAndChanges() async throws {
        let (store, chat) = try chat(ScriptedProvider(turns: [[.text("Ставлю длину."), Self.setLength], [.text("Готово.")]]))
        chat.draft = "Сделай длину 2 м"
        await chat.send()
        #expect(chat.error == nil && chat.draft.isEmpty)
        let rows = chat.rows
        guard rows.count == 5, case .user = rows[0], case .assistant = rows[1], case .tool(_, "set_parameter") = rows[2],
            case .chip(let chip) = rows[3], case .assistant(_, "Готово.") = rows[4]
        else {
            Issue.record("rows \(rows)")
            return
        }
        #expect(chat.label(of: chip) == "Длина: 1 м → 2 м")
        chat.undo(chip)
        #expect(store.graph.value(of: "body", key: "sizeX", registry: store.registry) == .number(1))
        guard case .chip(let undone) = chat.rows[3] else { return }
        #expect(undone.undone)
    }

    /// One call that changes many things is one chip, and it says how many.
    @Test func bigChipsSayHowMuchTheyChanged() async throws {
        let build = AssistantEvent.call(ToolCall(id: "b1", name: "build", arguments: ["parts": [["kind": "box"], ["kind": "sphere"]]]))
        let edit = AssistantEvent.call(
            ToolCall(id: "e1", name: "edit", arguments: ["ops": [["op": "set", "part": "body", "values": ["sizeX": "2 m"]], ["op": "remove", "part": "box1"]]]))
        let (_, chat) = try chat(ScriptedProvider(turns: [[build], [edit], [.text("Готово.")]]))
        chat.draft = "Собери"
        await chat.send()
        let chips = chat.rows.compactMap { row -> EditChip? in
            if case .chip(let chip) = row { chip } else { nil }
        }
        #expect(chips.map { chat.label(of: $0) } == ["Собрано деталей: 2", "Правок: 2"], "\(chat.error ?? "") \(chat.rows)")
    }

    /// The chat in the window can measure: a part asked to stand on the floor does, and the cell size of the run is known.
    @Test func theWindowsChatCanMeasureAndPlace() async throws {
        let store = ProjectStore(registry: FlowKinds.registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        let build = AssistantEvent.call(
            ToolCall(id: "b1", name: "build", arguments: ["parts": [["id": "slab", "kind": "box", "place": ["on": "floor"]]]]))
        let scene = AssistantEvent.call(ToolCall(id: "s1", name: "scene", arguments: [:]))
        let chat = ChatModel(store: store, runner: nil, library: nil, makeProvider: { _ in ScriptedProvider(turns: [[build], [scene], [.text("Готово.")]]) })
        chat.draft = "Собери плиту на полу"
        await chat.send()
        #expect(chat.error == nil)
        guard case .number(let z)? = store.graph.value(of: "slab", key: "z", registry: store.registry),
            case .number(let height)? = store.graph.value(of: "slab", key: "sizeZ", registry: store.registry)
        else {
            Issue.record("no slab")
            return
        }
        #expect(abs(z - height / 2) < 1e-3, "z \(z), height \(height)")
        let sizes = Fidelity.allCases.compactMap { chat.cellSize(of: AABB(min: [0, -0.5, 0], max: [2, 0.5, 1]), at: $0) }
        #expect(sizes.count == 4 && sizes == sizes.sorted(by: >), "\(sizes)")
        #expect(sizes.allSatisfy { $0 > 0.001 && $0 < 0.1 })
    }

    @Test func withoutAKeyItAsksForOne() async throws {
        let (_, chat) = try chat(nil)
        chat.draft = "Привет"
        await chat.send()
        #expect(chat.error?.contains("ключ") == true && chat.rows.isEmpty && chat.draft == "Привет")
    }

    /// A provider named only in `.env` is the one the panel's header names, not the settings' first choice.
    @Test func theHeaderNamesTheProviderTheEnvFileChooses() throws {
        let empty = try #require(UserDefaults(suiteName: "crucible-tests-nothing-chosen"))
        let service = try #require(ModelServices.all.first)
        for (name, title) in [("ollama", "Ollama · локально"), ("local", "Local · свой движок"), (service.id, service.title), ("custom", "Свой API")] {
            let chosen = ChatModel.choice(defaults: empty, environment: ["CRUCIBLE_PROVIDER": name], files: [])
            #expect(ChatPanel.title(chosen, claudeModel: ClaudeProvider.defaultModel) == title, "\(name)")
        }
        #expect(ChatPanel.title((.claude, nil), claudeModel: "claude-haiku-5-5").hasPrefix("Claude "))
    }

    /// The settings choose who answers; the user defaults are put back as they were.
    @Test func providerFollowsSettings() {
        let defaults = UserDefaults.standard
        let keys = [AssistantSettings.providerKey, AssistantSettings.ollamaModelKey, AssistantSettings.localAddressKey]
        let before = keys.map { defaults.object(forKey: $0) }
        defer { for (key, value) in zip(keys, before) { defaults.set(value, forKey: key) } }
        defaults.set("ollama", forKey: AssistantSettings.providerKey)
        defaults.set("qwen2.5:14b", forKey: AssistantSettings.ollamaModelKey)
        let local = ChatModel.fromSettings() as? OllamaProvider
        #expect(local?.model == "qwen2.5:14b")
        defaults.set("", forKey: AssistantSettings.ollamaModelKey)
        #expect((ChatModel.fromSettings() as? OllamaProvider)?.model == OllamaProvider.defaultModel)
        defaults.set("local", forKey: AssistantSettings.providerKey)
        defaults.set("", forKey: AssistantSettings.localAddressKey)
        #expect((ChatModel.fromSettings() as? LocalProvider)?.address == LocalProvider.defaultAddress)
        #expect((ChatModel.fromSettings() as? LocalProvider)?.constrainCalls == true)
        defaults.set("http://127.0.0.1:9009", forKey: AssistantSettings.localAddressKey)
        #expect((ChatModel.fromSettings() as? LocalProvider)?.address.port == 9009)
        defaults.set("claude", forKey: AssistantSettings.providerKey)
        #expect(ChatModel.fromSettings() is OllamaProvider == false && ChatModel.fromSettings() is LocalProvider == false)
    }

    /// A model that spends `usage` of its own and says its name.
    private struct Spender: LLMProvider {
        let name: String
        let model: String
        let usage: ClaudeUsage
        let meter: SpendMeter
        func respond(_ conversation: Conversation, tools: [ToolSpec]) -> AsyncThrowingStream<AssistantEvent, any Error> {
            meter.add(usage, model: model)
            return AsyncThrowingStream { continuation in
                continuation.yield(.text("Готово."))
                continuation.finish()
            }
        }
    }

    @Test func aMessageShowsWhoAnsweredItAndWhatItCost() async throws {
        // Haiku answers on 10 000 input and 2 000 output tokens, at 0.10 and 0.50 dollars a million: $0.002 by list price, under the
        // answer, once, for that message; a message that cost nothing (a model on this Mac) shows nothing.
        let store = ProjectStore(registry: ShapeKinds.registry)
        let chat = ChatModel(store: store, runner: nil, library: nil) { meter in
            let spender = Spender(name: "haiku", model: "claude-haiku-5-5", usage: ClaudeUsage(input: 10_000, output: 2_000), meter: meter)
            return RoutedProvider(tiers: [Tier(name: "haiku", provider: spender, rank: 1), Tier(name: "opus", provider: spender, rank: 2)]) { _ in .ask }
        }
        chat.draft = "Сколько весит брусок?"
        await chat.send()
        let costs = chat.rows.compactMap { row -> String? in if case .cost(_, let text) = row { text } else { nil } }
        #expect(costs == ["Haiku · $0,0020"], "\(chat.rows)")
        if case .cost = chat.rows.last { } else { Issue.record("the cost stands last, under the answer: \(chat.rows)") }
        let free = ChatModel(store: store, runner: nil, library: nil, makeProvider: { _ in ScriptedProvider(turns: [[.text("Готово.")]]) })
        free.draft = "Привет"
        await free.send()
        #expect(!free.rows.contains { if case .cost = $0 { true } else { false } })
    }

    @Test func eachMessageNamesOnlyWhoAnsweredIt() async throws {
        // The first message is a question, Haiku's; the second a build that Haiku's rung does not start, Opus's: the second's words name
        // Opus alone, and each costs what it cost.
        let store = ProjectStore(registry: ShapeKinds.registry)
        let kinds = KindsInTurn([.ask, .build])
        let chat = ChatModel(store: store, runner: nil, library: nil) { meter in
            let haiku = Spender(name: "haiku", model: "claude-haiku-5-5", usage: ClaudeUsage(input: 10_000), meter: meter)
            let opus = Spender(name: "opus", model: "claude-opus-5-5", usage: ClaudeUsage(input: 1_000), meter: meter)
            return RoutedProvider(
                tiers: [Tier(name: "haiku", provider: haiku, rank: 1, starts: [.ask]), Tier(name: "opus", provider: opus, rank: 2, starts: [.build])]
            ) { _ in kinds.next() }
        }
        chat.draft = "Что это?"
        await chat.send()
        chat.draft = "Собери крыло"
        await chat.send()
        let costs = chat.rows.compactMap { row -> String? in if case .cost(_, let text) = row { text } else { nil } }
        #expect(costs == ["Haiku · $0,0010", "Opus · $0,0040"], "\(costs)")
    }

    /// The kinds a classifier gives, one for each message.
    private final class KindsInTurn: @unchecked Sendable {
        private let lock = NSLock()
        private var left: [RequestKind]
        init(_ kinds: [RequestKind]) { left = kinds }
        func next() -> RequestKind { lock.withLock { left.isEmpty ? .build : left.removeFirst() } }
    }

    @Test func theLabelNamesEachTierInTheOrderItAnsweredAndTheSpend() {
        #expect(ChatModel.costLabel(models: ["haiku", "haiku", "opus", "haiku"], dollars: 0.01234) == "Haiku → Opus → Haiku · $0,0123")
        #expect(ChatModel.costLabel(models: ["claude-opus-5-5"], dollars: 1.5) == "Opus 5.5 · $1,5000")
        #expect(ChatModel.costLabel(models: [], dollars: 0.0004) == "$0,0004")
    }

    @Test func autoModeBuildsTheLadder() throws {
        // Haiku below Opus, on the policy the settings say (by need when they say none), the same key for both; Local's node below
        // them, strict and taking only the single-number commands, when it is switched on.
        let suite = try #require(UserDefaults(suiteName: "crucible-ladder-\(UUID().uuidString)"))
        let plain = ChatModel.hybrid(key: "k", defaults: suite)
        #expect(plain.tiers.map(\.name) == ["haiku", "opus"] && plain.policy == .whenNeeded)
        #expect((plain.tiers[0].provider as? ClaudeProvider)?.model == ClaudeProvider.defaultModel)
        #expect((plain.tiers[1].provider as? ClaudeProvider)?.model == AssistantSettings.defaultOpusModel)
        suite.set("claude-opus-5", forKey: AssistantSettings.opusModelKey)
        suite.set("never", forKey: AssistantSettings.opusPolicyKey)
        suite.set(true, forKey: AssistantSettings.hybridLocalKey)
        suite.set("http://127.0.0.1:9009", forKey: AssistantSettings.localAddressKey)
        let local = ChatModel.hybrid(key: "k", defaults: suite)
        #expect(local.tiers.map(\.name) == ["local", "haiku", "opus"] && local.policy == .never)
        #expect((local.tiers[2].provider as? ClaudeProvider)?.model == "claude-opus-5" && local.tiers[0].strict && local.tiers[0].starts == [.edit1])
        #expect((local.tiers[0].provider as? LocalProvider)?.address.port == 9009)
    }

    /// The conversation after one exchange, drawn off screen; kept as PNG when CRUCIBLE_SNAPSHOT_DIR is set.
    @Test func transcriptDraws() async throws {
        let (_, chat) = try chat(ScriptedProvider(turns: [[.text("Ставлю длину 2 м."), Self.setLength], [.text("Готово: **2 м**.")]]))
        chat.draft = "Сделай длину 2 м"
        await chat.send()
        let renderer = ImageRenderer(content: ChatTranscript(model: chat).padding(12).frame(width: 340).background(.white))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(image.width >= 680 && image.height > 200)
        if let directory = ProcessInfo.processInfo.environment["CRUCIBLE_SNAPSHOT_DIR"] {
            let bitmap = NSBitmapImageRep(cgImage: image)
            try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: directory).appending(path: "chat.png"))
        }
    }
}
