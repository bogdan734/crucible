import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_stress` asked of an assembly; FreeCAD builds and fuses the parts and CalculiX solves them, so the suite waits for
/// `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADAssemblyStressToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
    }

    private func call(_ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: "cad_stress", arguments: arguments), turn: UUID())
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    /// A block 10 x 10 x 20 mm of steel on the ground and one of aluminium on top of it.
    private func stack() async {
        let lower: JSONValue = ["id": "lower", "name": "Lower", "material": "steel", "features": [["kind": "box", "id": "body", "size": [10, 10, 20]]]]
        let upper: JSONValue = ["id": "upper", "name": "Upper", "material": "aluminium", "z": "20 mm", "features": [["kind": "box", "id": "body", "size": [10, 10, 20]]]]
        let outcome = await tools.call(
            ToolCall(id: "assemble", name: "cad_assemble", arguments: ["id": "stack", "name": "Stack", "parts": [lower, upper], "ground": "lower", "mates": []]), turn: UUID())
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
    }

    private let held: JSONValue = [["part": "lower", "face": "bottom"]]
    private let pressed: JSONValue = [["region": ["part": "upper", "face": "top"], "force": [0, 0, -10000]]]

    @Test func aStackIsAnsweredPartByPartWithItsJointBonded() async throws {
        await stack()
        let outcome = await call(["part": "stack", "supports": held, "loads": pressed, "meshSize": 2.5])
        let result = outcome.result
        #expect(result["error"] == nil, "\(result)")
        #expect(result["verdict"]?.string?.hasPrefix("holds: the most loaded part, lower") == true, "\(result["verdict"] ?? "none")")
        guard case .array(let parts)? = result["parts"], parts.count == 2 else {
            Issue.record("no parts: \(result)")
            return
        }
        // Both carry about 100 MPa; the steel, at 235 MPa, has the smaller margin than the aluminium at 276.
        #expect(parts[0]["part"]?.string == "lower" && parts[0]["material"]?.string == "steel" && parts[1]["material"]?.string == "aluminium", "\(parts)")
        // Steel and aluminium in a row: F L / A (1 / Es + 1 / Ea) = 0.0385 mm.
        #expect(abs(number(result["movement"]?["largestMm"]) - 0.0385) / 0.0385 < 0.03, "\(result["movement"] ?? "none")")
        guard case .array(let joints)? = result["joints"], joints.count == 1 else {
            Issue.record("no joints: \(result)")
            return
        }
        #expect(joints[0]["verdict"]?.string?.hasPrefix("stays shut") == true && joints[0]["between"] == ["lower", "upper"], "\(joints[0])")
        #expect(result["note"]?.string?.contains("bonded") == true && outcome.edits.isEmpty, "\(result)")
        // Pulled apart instead, the joint would open all over.
        let pulled = await call(["part": "stack", "supports": held, "loads": [["region": ["part": "upper", "face": "top"], "force": [0, 0, 10000]]], "meshSize": 2.5]).result
        guard case .array(let opened)? = pulled["joints"], let verdict = opened.first?["verdict"]?.string else {
            Issue.record("no joints: \(pulled)")
            return
        }
        #expect(verdict.hasPrefix("opens over 100 % of it"), "\(verdict)")
        #expect(abs(number(result["massKg"]) - 0.0211) < 1e-4, "15.7 g of steel and 5.4 of aluminium: \(result["massKg"] ?? "none")")
        await builder.stop()
    }

    @Test func aMistakeNamesThePartsOfTheAssembly() async throws {
        await stack()
        let nowhere = await call(["part": "stack", "supports": [["part": "middle", "face": "bottom"]], "loads": pressed]).result["error"]?.string
        #expect(nowhere == "supports[0].part must name a part of the assembly: one of lower, upper", "\(nowhere ?? "none")")
        let plastic = await call(["part": "stack", "supports": held, "loads": pressed, "plastic": true]).result["error"]?.string
        #expect(plastic == "plastic is for one part: ask it of a part of stack", "\(plastic ?? "none")")
        await builder.stop()
    }
}
