import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// What a tool says it is doing while it works, so that the chat can show it under the conversation.
@MainActor private final class Said {
    var lines: [String] = []
}

/// A build says which part it is on, and a strength study that it is computing; the session keeps the line only while the tool
/// runs. FreeCAD builds the solids, so most of the suite waits for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized) struct CADProgressTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let said = Said()

    private func makeTools(_ builder: CADPartBuilder?) throws -> ToolBox {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        let tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
        tools.onProgress = { [said] line in said.lines.append(line) }
        return tools
    }

    private func block(_ id: String, _ name: String) -> JSONValue {
        ["id": .string(id), "name": .string(name), "features": [["kind": "box", "id": "body", "size": [20, 10, 5]]]]
    }

    @Test(.enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) func aBuildSaysWhichOfTheSeveralPartsItIsOn() async throws {
        let builder = CADPartBuilder()
        let tools = try makeTools(builder)
        let parts: JSONValue = [block("base", "Основание"), block("post", "Стойка"), block("lid", "Крышка")]
        let outcome = await tools.call(ToolCall(id: "c", name: "cad_build", arguments: ["parts": parts]), turn: UUID())
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(
            said.lines == ["Строю деталь 1 из 3: «Основание»", "Строю деталь 2 из 3: «Стойка»", "Строю деталь 3 из 3: «Крышка»"],
            "\(said.lines)")
        await builder.stop()
    }

    @Test(.enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) func aBuildOfOnePartNamesItWithoutACount() async throws {
        let builder = CADPartBuilder()
        let tools = try makeTools(builder)
        let outcome = await tools.call(ToolCall(id: "c", name: "cad_build", arguments: ["parts": [block("body", "Корпус")]]), turn: UUID())
        #expect(outcome.result["error"] == nil && said.lines == ["Строю деталь «Корпус»"], "\(said.lines)")
        await builder.stop()
    }

    @Test(.enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) func aStrengthStudySaysItIsComputing() async throws {
        let builder = CADPartBuilder()
        let tools = try makeTools(builder)
        _ = await tools.call(ToolCall(id: "c", name: "cad_build", arguments: ["parts": [block("beam", "Балка")]]), turn: UUID())
        said.lines = []
        let study: JSONValue = [
            "part": "beam", "material": "steel", "supports": [["face": "left"]],
            "loads": [["region": ["face": "right"], "force": [0, 0, -10]]],
        ]
        let outcome = await tools.call(ToolCall(id: "c", name: "cad_stress", arguments: study), turn: UUID())
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(said.lines.first == "Считаю прочность «Балка»: сетка и расчёт, это до минуты", "\(said.lines)")
        await builder.stop()
    }

    @Test func theSessionHoldsTheLineWhileAToolRunsAndLetsGoOfItAfterTheCall() async throws {
        let box = ToolBox(store: ProjectStore(registry: ShapeKinds.registry), presets: [], library: nil, runner: nil)
        let session = AssistantSession(
            provider: ScriptedProvider(turns: [[.call(ToolCall(id: "c1", name: "find_parameters", arguments: ["query": "длина"]))], [.text("Готово.")]]),
            tools: box)
        #expect(session.progress == nil)
        box.report("Строю деталь 1 из 2: «Корпус»")
        #expect(session.progress == "Строю деталь 1 из 2: «Корпус»")
        try await session.send("Найди длину")
        #expect(session.progress == nil, "nothing is going on after the call")
    }
}
