import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_wear` of an assembly; FreeCAD builds and fuses the parts and CalculiX finds the force across the joint, so the suite waits for
/// `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADWearToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let builder = CADPartBuilder()
    private let tools: ToolBox

    init() throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        tools = ToolBox(store: store, presets: [], library: nil, runner: nil, scene: try SceneProbe(), cad: builder)
    }

    private func call(_ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: "cad_wear", arguments: arguments), turn: UUID()).result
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

    private func asked(_ force: Double, _ more: [String: JSONValue] = [:]) -> JSONValue {
        var arguments: [String: JSONValue] = [
            "part": "stack", "between": ["lower", "upper"], "supports": [["part": "lower", "face": "bottom"]],
            "loads": [["region": ["part": "upper", "face": "top"], "force": [0, 0, .number(force)]]], "slidePerCycleMm": 5, "cycles": 1e5,
            "lubrication": "good", "allowableMm": 0.1,
        ]
        arguments.merge(more) { _, new in new }
        return .object(arguments)
    }

    @Test func whatIsOddAboutAPartsCardIsSaidWithItsWear() async throws {
        // The upper block made of a card whose density slipped a unit: the wear of the joint says it.
        await stack()
        _ = await tools.call(ToolCall(id: "card", name: "add_component", arguments: ["kind": "material", "name": "Сплав", "values": ["youngs": "70 GPa", "poisson": "0.33", "density": "2.7 kg/m3", "yieldStrength": "250 MPa", "conductivity": "150 W/(m*K)", "expansion": "23 um/(m*K)"]]), turn: UUID())
        let card = try #require(store.graph.components.values.first { $0.kind == "material" })
        _ = await tools.call(
            ToolCall(id: "set", name: "set_parameter", arguments: ["component": "upper", "key": "materialCard", "value": .string(card.id.raw)]), turn: UUID())
        // Its hardness comes from its family.
        _ = await tools.call(
            ToolCall(id: "family", name: "set_parameter", arguments: ["component": .string(card.id.raw), "key": "family", "value": "aluminium"]), turn: UUID())
        let result = await call(asked(-10_000))
        #expect(result["materialNotes"] == ["material Сплав: its stiffness over its density, 2.59e+04 MN·m/kg, is outside 0.1 to 200, where the solids one knows lie: a slipped unit?"], "\(result)")
        await builder.stop()
    }

    @Test func aPressedJointWearsByTheForceAcrossIt() async throws {
        await stack()
        let result = await call(asked(-10_000))
        #expect(result["error"] == nil, "\(result)")
        // 10 kN across 100 mm² of aluminium on steel, oiled well, 500 m: K = 1e-5 over 931.6 MPa gives 53.7 mm³, 0.537 mm deep, from a
        // third to three times; 0.1 mm is worn in 6 211 to 55 900 cycles, before the 1e5 asked.
        guard case .array(let force)? = result["joint"]?["forceN"], force.count == 2, case .array(let depth)? = result["depthUm"], depth.count == 2 else {
            Issue.record("no force or depth: \(result)")
            return
        }
        #expect(force.allSatisfy { abs(number($0) - 10_000) / 10_000 < 0.02 } && abs(number(result["joint"]?["areaMm2"]) - 100) < 0.5, "\(result["joint"] ?? "none")")
        let pressed = number(force[0]) / 10_000
        #expect(abs(number(depth[0]) - 536.7 / 3 * pressed) < 0.5 && abs(number(depth[1]) - 536.7 * 3 * pressed) < 3, "\(depth)")
        #expect(result["softer"]?["part"] == "upper" && result["coefficient"]?["pairing"] == "compatible", "\(result)")
        // The mesh differs a little from run to run, and the force with it: the cycles scale by the force found.
        #expect(result["verdict"]?.string?.contains("it wears past the 0.1 mm allowed before them, in ") == true, "\(result["verdict"] ?? "none")")
        guard case .array(let lasting)? = result["cyclesToAllowable"], lasting.count == 2 else {
            Issue.record("no cycles: \(result)")
            return
        }
        #expect(abs(number(lasting[0]) * pressed - 6211) < 10 && abs(number(lasting[1]) * pressed - 55_900) < 60, "\(lasting)")
        await builder.stop()
    }

    @Test func aScrewedJointWearsByItsClampAtTheLeastAndTheLargestPreload() async throws {
        let plate: JSONValue = [
            ["kind": "box", "id": "block", "size": [40, 40, 10], "at": [-20, -20, 0]], ["kind": "cylinder", "id": "hole", "radius": 4.5, "height": 10],
            ["kind": "cut", "id": "plate", "base": "block", "tool": "hole"],
        ]
        let screw: JSONValue = [
            ["kind": "cylinder", "id": "head", "radius": 7, "height": 5, "at": [0, 0, -5]], ["kind": "cylinder", "id": "shank", "radius": 4, "height": 20],
            ["kind": "union", "id": "headed", "base": "head", "tool": "shank"], ["kind": "cylinder", "id": "nut", "radius": 7, "height": 5, "at": [0, 0, 20]],
            ["kind": "union", "id": "screw", "base": "headed", "tool": "nut"],
        ]
        let parts: JSONValue = [
            ["id": "lower", "name": "Lower", "material": "aluminium", "features": plate],
            ["id": "upper", "name": "Upper", "material": "aluminium", "z": "10 mm", "features": plate], ["id": "bolt", "name": "Bolt", "material": "steel", "features": screw],
        ]
        let built = await tools.call(ToolCall(id: "assemble", name: "cad_assemble", arguments: ["id": "joint", "name": "Joint", "parts": parts, "ground": "lower", "mates": []]), turn: UUID())
        #expect(built.result["error"] == nil, "\(built.result)")
        let result = await call([
            "part": "joint", "between": ["lower", "upper"], "supports": [["part": "lower", "face": "bottom"]], "screws": [["part": "bolt", "size": "M8", "torqueNm": 25]],
            "slidePerCycleMm": 1, "cycles": 1e5, "lubrication": "good", "meshSize": 3,
        ])
        #expect(result["error"] == nil, "\(result)")
        // 25 N·m on an M8: 18.4 kN at the largest preload, 18.4 / 1.6 less settling at the least, all of it pressing the plates together.
        guard case .array(let force)? = result["joint"]?["forceN"], force.count == 2 else {
            Issue.record("no force: \(result)")
            return
        }
        #expect((8000...11_600).contains(number(force[0])) && (17_500...18_700).contains(number(force[1])), "\(force)")
        #expect(result["coefficient"]?["pairing"] == "identical" && result["softer"]?["material"] == "aluminium", "\(result)")
        await builder.stop()
    }

    @Test func aJointPulledApartOrMisnamedIsToldSo() async throws {
        await stack()
        let apart = await call(asked(10_000))["error"]?.string
        #expect(apart == "lower and upper are pulled apart: nothing presses the joint shut, so it does not wear by sliding", "\(apart ?? "none")")
        let stranger = await call(asked(-10_000, ["between": ["lower", "lid"]]))["error"]?.string
        #expect(stranger == "between must name two parts of the assembly; the parts are lower, upper", "\(stranger ?? "none")")
        let cycled = await call(asked(-10_000, ["cycle": ["ratio": -1]]))["error"]?.string
        #expect(cycled?.hasPrefix("cycle is for cad_stress") == true, "\(cycled ?? "none")")
        await builder.stop()
    }
}
