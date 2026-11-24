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
        return (store, ChatModel(store: store, runner: nil, library: nil, makeProvider: { provider }))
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
        let chat = ChatModel(store: store, runner: nil, library: nil, makeProvider: { ScriptedProvider(turns: [[build], [scene], [.text("Готово.")]]) })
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
