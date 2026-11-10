import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// `cad_assemble` over a wind-tunnel project; FreeCAD builds the solids and solves the mates, so the suite waits for
/// `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADAssembleToolTests {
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

    /// A block 40 x 20 x 10 mm with a 6.4 mm hole at (20, 10), and a pin 6 mm across, 30 mm long.
    private static let block: JSONValue = [
        "id": "block",
        "features": [
            ["kind": "box", "id": "body", "size": [40, 20, 10]],
            ["kind": "cylinder", "id": "bore", "radius": 3.2, "height": 10, "at": [20, 10, 0]],
            ["kind": "cut", "id": "block", "base": "body", "tool": "bore"],
        ],
    ]
    private static let pin: JSONValue = ["id": "pin", "features": [["kind": "cylinder", "id": "pin", "radius": 3, "height": 30]]]
    private static func cube(_ id: String) -> JSONValue { ["id": .string(id), "features": [["kind": "box", "id": "cube", "size": [10, 10, 10]]]] }

    /// The pin stands in the hole with its foot level with the block's.
    private static let pinInTheHole: JSONValue = [
        ["kind": "concentric", "a": ["part": "block", "axis": "z"], "b": ["part": "pin", "axis": "z"]],
        ["kind": "coincident", "a": ["part": "block", "face": "bottom"], "b": ["part": "pin", "face": "bottom"], "flush": true],
    ]

    private func position(of id: ComponentID) throws -> SIMD3<Double> {
        func number(_ key: ParamKey) throws -> Double {
            guard case .number(let value)? = store.graph.value(of: id, key: key, registry: store.registry) else { throw Missing() }
            return value
        }
        return SIMD3(try number("x"), try number("y"), try number("z"))
    }

    private struct Missing: Error {}

    /// The pin stands in the hole: at the block's (20, 10) mm, its foot on the block's.
    private func expectPinInTheHole() throws {
        let apart = try position(of: "pin") - position(of: "block")
        #expect(simd_length(apart - [0.02, 0.01, 0]) < 1e-6, "\(apart)")
    }

    @Test func putsAPinInABlockInOneCall() async throws {
        let before = store.graph
        let outcome = await call("cad_assemble", ["id": "unit", "parts": [Self.block, Self.pin], "ground": "block", "mates": Self.pinInTheHole])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(outcome.result["assembled"] == "unit" && outcome.result["interferences"] == [] && outcome.result["unmated"] == nil, "\(outcome.result)")
        #expect(store.graph.components["unit"]?.kind == "group" && store.graph.components["unit"]?.parent == "tunnel")
        #expect(store.graph.components["block"]?.parent == "unit" && store.graph.components["pin"]?.parent == "unit")
        try expectPinInTheHole()
        guard case .array(let bill)? = outcome.result["bom"] else {
            Issue.record("the answer has no bill: \(outcome.result)")
            return
        }
        #expect(bill.count == 2 && bill.allSatisfy { $0["count"] == 1 }, "\(bill)")
        #expect(outcome.edits.count == 1, "\(outcome.edits)")
        _ = await call("undo", [:])
        #expect(store.graph == before, "one call, one undo")
        await builder.stop()
    }

    @Test func partsThatAreInTheModelAlreadyJoinTheAssembly() async throws {
        _ = await call("cad_build", ["parts": [Self.block, Self.pin]])
        let outcome = await call("cad_assemble", ["id": "unit", "parts": ["block", "pin"], "ground": "block", "mates": Self.pinInTheHole])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(store.graph.components["block"]?.parent == "unit" && store.graph.components["pin"]?.parent == "unit")
        try expectPinInTheHole()
        await builder.stop()
    }

    @Test func anAssemblyThatExistsIsSolvedAgainFromItsOwnMates() async throws {
        _ = await call("cad_assemble", ["id": "unit", "parts": [Self.block, Self.pin], "ground": "block", "mates": Self.pinInTheHole])
        _ = await call("edit", ["ops": [["op": "set", "part": "pin", "values": ["x": "0.5 m", "z": "0.3 m"]]]])
        #expect(try position(of: "pin").x > 0.4, "the pin is out of the hole")
        let outcome = await call("cad_assemble", ["assembly": "unit"])
        #expect(outcome.result["error"] == nil && outcome.result["assembled"] == "unit", "\(outcome.result)")
        try expectPinInTheHole()
        await builder.stop()
    }

    @Test func overlapsAndPartsNoMateReachesAreSaid() async throws {
        // Both cubes start at the centre of the group, one on the other.
        let outcome = await call("cad_assemble", ["parts": [Self.cube("a"), Self.cube("b")], "ground": "a", "mates": []])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(outcome.result["unmated"] == ["b"], "\(outcome.result)")
        guard case .array(let found)? = outcome.result["interferences"], found.count == 1 else {
            Issue.record("no overlap told: \(outcome.result)")
            return
        }
        #expect(found[0]["a"] == "a" && found[0]["b"] == "b")
        #expect(abs((found[0]["volume"]?.number ?? 0) - 1e-6) < 1e-9, "\(found)")
        await builder.stop()
    }

    @Test func aMateThatCannotHoldIsNamedAndNothingIsKept() async throws {
        let before = store.graph
        let plate: JSONValue = ["id": "plate", "features": [["kind": "box", "id": "plate", "size": [20, 20, 2]]]]
        let mates: JSONValue = [
            ["kind": "distance", "a": ["part": "block", "face": "top"], "b": ["part": "plate", "face": "bottom"], "value": 0],
            ["kind": "distance", "a": ["part": "block", "face": "top"], "b": ["part": "plate", "face": "bottom"], "value": 5],
        ]
        let outcome = await call("cad_assemble", ["parts": [Self.block, plate], "ground": "block", "mates": mates])
        let message = try #require(outcome.result["error"]?.string, "\(outcome.result)")
        #expect(message.hasPrefix("mates[1] (distance block to plate): the faces are 0 mm apart, asked 5"), "\(message)")
        #expect(store.graph == before)
        await builder.stop()
    }

    @Test func aCallThatCannotBeReadIsNamed() async throws {
        let before = store.graph
        func said(_ arguments: JSONValue) async -> String? { await call("cad_assemble", arguments).result["error"]?.string }
        #expect(await said([:]) == "give the parts of a new assembly in parts, or the id of an assembly in assembly")
        #expect(await said(["parts": [Self.block, Self.pin], "mates": Self.pinInTheHole]) == "ground is required: the id of the part that stays where it is")
        #expect(
            await said(["parts": [Self.block, Self.pin], "ground": "ghost", "mates": []])
                == "ground: ghost is not a part of the assembly (the parts are block, pin)")
        let glue: JSONValue = [["kind": "glue", "a": ["part": "block", "face": "top"], "b": ["part": "pin", "face": "bottom"]]]
        #expect(await said(["parts": [Self.block, Self.pin], "ground": "block", "mates": glue]) == "mates[0].kind must be one of fixed, coincident, concentric, distance, angle")
        #expect(await said(["assembly": "tunnel"]) == "assembly: tunnel is a wind_tunnel, not a group of CAD parts; name an assembly, or leave it out and give parts")
        #expect(store.graph == before)
    }
}
