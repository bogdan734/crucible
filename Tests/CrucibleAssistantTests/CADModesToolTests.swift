import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_modes` over a wind-tunnel project; FreeCAD builds the solid and CalculiX solves it, so the suite waits for
/// `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADModesToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
    }

    private func call(_ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: "cad_modes", arguments: arguments), turn: UUID())
    }

    private func make(_ id: String, material: String? = nil, _ feature: JSONValue) async {
        var part: [String: JSONValue] = ["id": .string(id), "features": [feature]]
        part["material"] = material.map { .string($0) }
        _ = await tools.call(ToolCall(id: "build", name: "cad_build", arguments: ["parts": [.object(part)]]), turn: UUID())
    }

    private static let strip: JSONValue = ["kind": "box", "id": "body", "size": [200, 10, 5]]

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    private func modes(_ result: JSONValue) -> [JSONValue] {
        guard case .array(let modes)? = result["modes"] else { return [] }
        return modes
    }

    @Test func aStripHeldAtOneEndIsAnsweredInHertzAndIsOfTheMaterialThePartHas() async throws {
        await make("strip", material: "steel", Self.strip)
        let outcome = await call(["part": "strip", "supports": [["face": "left"]], "count": 2, "meshSize": 2.5])
        let result = outcome.result
        #expect(result["error"] == nil, "\(result)")
        // 200 x 10 x 5 mm of steel held at one end: 1.875^2 / (2 pi) sqrt(E I / (rho A L^4)) = 104.4 Hz bent flat, twice that on edge.
        let found = modes(result)
        #expect(found.count == 2, "\(result)")
        #expect(abs(number(found.first?["hz"]) - 104.4) / 104.4 < 0.03 && abs(number(found.last?["hz"]) - 208.9) / 208.9 < 0.03, "\(found)")
        #expect(result["material"]?["name"]?.string == "steel" && abs(number(result["massKg"]) - 0.0785) < 1e-4 && result["note"] == nil, "\(result)")
        #expect(outcome.edits.isEmpty, "the model is not changed")
        await builder.stop()
    }

    @Test func aFreePartIsToldItAlsoMovesAsAWhole() async throws {
        await make("strip", Self.strip)
        let result = await call(["part": "strip", "material": "aluminium", "count": 1, "meshSize": 2.5]).result
        #expect(result["error"] == nil, "\(result)")
        #expect(modes(result).count == 1 && result["note"]?.string?.contains("moves as a whole") == true, "\(result)")
        await builder.stop()
    }

    @Test func aMistakeIsAnsweredWithItsPlaceAndWhatWouldWork() async throws {
        await make("rod", ["kind": "cylinder", "id": "rod", "radius": 5, "height": 50])
        let nowhere = await call(["part": "rod", "material": "steel", "supports": [["face": "left"]], "count": 1]).result["error"]?.string
        #expect(nowhere?.hasPrefix("supports[0]") == true && nowhere?.contains("no flat face looking left") == true, "\(nowhere ?? "none")")
        let many = await call(["part": "rod", "material": "steel", "count": 50]).result["error"]?.string
        #expect(many?.contains("count must be a whole number of modes, 1 to 30") == true, "\(many ?? "none")")
        let notAPart = await call(["part": "tunnel", "material": "steel"]).result["error"]?.string
        #expect(notAPart?.contains("wind_tunnel") == true, "\(notAPart ?? "none")")
        await builder.stop()
    }
}
