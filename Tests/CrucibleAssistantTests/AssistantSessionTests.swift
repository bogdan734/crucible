import CrucibleCore
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

@MainActor @Suite struct AssistantSessionTests {
    private func session(_ turns: [[AssistantEvent]], maxRounds: Int = AssistantSession.defaultRounds) throws -> (ProjectStore, AssistantSession) {
        let store = ProjectStore(registry: ShapeKinds.registry)
        try store.apply(.add(Component(id: "body", kind: "box", name: "Кузов")), origin: .user)
        let tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
        return (store, AssistantSession(provider: ScriptedProvider(turns: turns), tools: tools, maxRounds: maxRounds))
    }

    private static func call(_ name: String, _ arguments: JSONValue, id: String = "c1") -> AssistantEvent {
        .call(ToolCall(id: id, name: name, arguments: arguments))
    }

    private static let setLength = call("set_parameter", ["component": "body", "key": "sizeX", "value": "2 m"])

    private func length(_ store: ProjectStore) -> ParamValue? {
        store.graph.value(of: "body", key: "sizeX", registry: store.registry)
    }

    @Test func toolCallEditsWithAssistantOrigin() async throws {
        let (store, session) = try session([[.text("Ставлю длину. "), Self.setLength], [.text("Готово: 2 м.")]])
        try await session.send("Сделай длину 2 м")
        #expect(length(store) == .number(2))
        guard case .assistant? = store.journal.last?.origin else {
            Issue.record("origin \(String(describing: store.journal.last?.origin))")
            return
        }
        #expect(session.conversation.messages.map(\.role) == [.user, .assistant, .tool, .assistant])
        #expect(session.conversation.messages.last?.text == "Готово: 2 м.")
        #expect(session.chips.count == 1 && session.chips.first?.edit.key == "sizeX" && !session.busy)
        #expect(session.conversation.system.contains("body"))
    }

    @Test func chipUndoRestoresValue() async throws {
        let (store, session) = try session([[Self.setLength], [.text("Готово.")], [Self.call("undo", [:])], [.text("Нечего.")]])
        try await session.send("Сделай длину 2 м")
        let chip = try #require(session.chips.first)
        try session.undo(chip)
        #expect(length(store) == .number(1) && store.journal.last?.origin == .user)
        #expect(session.chips.first?.undone == true)
        // The person took it back already, so the assistant's own undo finds nothing.
        try await session.send("Отмени")
        #expect(length(store) == .number(1))
        #expect(session.conversation.messages.last { $0.role == .tool }?.text.contains("error") == true)
    }

    /// The chat lets a model work through a build; the evaluation holds it to fewer steps. Each session has its own limit.
    @Test func roundLimitIsPerSession() async throws {
        let looping = Array(repeating: [Self.call("find_parameters", ["query": "длина"])], count: 40)
        let (store, short) = try session(looping, maxRounds: 3)
        try await short.send("Найди длину")
        #expect(short.conversation.messages.count { !$0.calls.isEmpty } == 3)
        #expect(short.conversation.messages.last?.role == .tool && short.notice?.contains("3") == true && !short.busy)

        let tools = ToolBox(store: store, presets: [], library: nil, runner: nil)
        let usual = AssistantSession(provider: ScriptedProvider(turns: looping), tools: tools)
        try await usual.send("Найди длину")
        #expect(AssistantSession.defaultRounds == 24 && usual.maxRounds == 24)
        #expect(usual.conversation.messages.count { !$0.calls.isEmpty } == 24)
    }

    /// A new component reaches the model as a note after the tool's result; the system prompt stays as it was.
    @Test func projectChangesArriveAsNotes() async throws {
        let add = Self.call("add_component", ["kind": "sphere", "parent": "body"])
        let (_, session) = try session([[add], [.text("Добавил.")]])
        let system = session.conversation.system
        try await session.send("Добавь сферу")
        #expect(session.conversation.system == system)
        #expect(session.conversation.messages.map(\.role) == [.user, .assistant, .tool, .system, .assistant])
        #expect(session.conversation.messages[3].text.contains("sphere1"))
    }

    @Test func toolErrorReachesModel() async throws {
        let wrong = Self.call("set_parameter", ["component": "body", "key": "sizeX", "value": "2 kg"])
        let (store, session) = try session([[wrong], [.text("Не та единица.")]])
        try await session.send("Сделай длину 2 кг")
        #expect(length(store) == .number(1) && session.chips.isEmpty)
        #expect(session.conversation.messages.first { $0.role == .tool }?.text.contains("error") == true)
    }
}
