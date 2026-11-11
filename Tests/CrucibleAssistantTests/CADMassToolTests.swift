import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// What the CAD answers say of the mass of a part: where the centre is always, and with a material the mass and the moments of inertia,
/// after every step as well.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADMassToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID())
    }

    /// A block 100 x 60 x 40 mm, with the extra members of the part (a material) laid over it.
    private func block(_ extra: [String: JSONValue] = [:]) -> JSONValue {
        var part: [String: JSONValue] = ["id": "block", "features": [["kind": "pad", "id": "base", "sketch": ["rect": [100, 60]], "distance": 40]]]
        part.merge(extra) { _, new in new }
        return ["parts": [.object(part)]]
    }

    private func solid(_ outcome: ToolOutcome) -> JSONValue? {
        guard case .array(let rows)? = outcome.result["parts"], let first = rows.first else { return nil }
        return first["solid"]
    }

    private func numbers(_ value: JSONValue?) -> [Double] {
        guard case .array(let items)? = value else { return [] }
        return items.compactMap(\.number)
    }

    private func close(_ found: [Double], _ wanted: [Double], within share: Double = 1e-3) -> Bool {
        found.count == wanted.count && zip(found, wanted).allSatisfy { abs($0 - $1) <= share * abs($1) }
    }

    @Test func everyPartSaysWhereItsCentreOfMassIs() async throws {
        let outcome = await call("cad_build", block())
        let row = try #require(solid(outcome), "\(outcome.result)")
        #expect(close(numbers(row["centerOfMass"]), [0.05, 0.03, 0.02]), "\(row)")
        #expect(row["mass"] == nil && row["material"] == nil && row["inertia"] == nil, "no material, no mass: \(row)")
        await builder.stop()
    }

    @Test func aPartOfSteelSaysItsMassAndItsMomentsOfInertia() async throws {
        let outcome = await call("cad_build", block(["material": "steel"]))
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let row = try #require(solid(outcome), "\(outcome.result)")
        // 100 × 60 × 40 mm = 2.4e-4 m³ of steel at 7850 kg/m³.
        let mass = 7850 * 2.4e-4
        #expect(row["material"] == "steel" && close([row["mass"]?.number ?? .nan], [mass]), "\(row)")
        // m (b² + c²) / 12 about each axis through the centre, smallest first: about the 100 mm side, the 60 mm, the 40 mm.
        let moments = [mass * (0.0036 + 0.0016) / 12, mass * (0.01 + 0.0016) / 12, mass * (0.01 + 0.0036) / 12]
        #expect(close(numbers(row["inertia"]), moments), "\(row["inertia"] ?? "none"), wanted \(moments)")
        guard case .array(let steps)? = row["steps"], let step = steps.first else {
            Issue.record("a step expected: \(row)")
            return
        }
        #expect(close([step["mass"]?.number ?? .nan], [mass]), "a step says its mass as well: \(step)")
        await builder.stop()
    }

    @Test func theMaterialIsSetLaterAndTheNextAnswerHasTheMass() async throws {
        _ = await call("cad_build", block())
        let edited = await call("cad_edit", ["ops": [["op": "set", "part": "block", "values": ["material": "aluminium"]]]])
        #expect(edited.result["error"] == nil, "\(edited.result)")
        let row = try #require(solid(edited), "\(edited.result)")
        #expect(row["material"] == "aluminium" && close([row["mass"]?.number ?? .nan], [2700 * 2.4e-4]), "\(row)")
        #expect(store.graph.components["block"]?.values["material"] == .choice("aluminium"))
        await builder.stop()
    }

    @Test func aMaterialThatIsNoneOfTheKnownIsRefusedInWordsThatListThem() async throws {
        let outcome = await call("cad_build", block(["material": "unobtainium"]))
        let message = try #require(outcome.result["error"]?.string, "\(outcome.result)")
        #expect(message.contains("steel") && message.contains("aluminium"), "\(message)")
        await builder.stop()
    }
}
