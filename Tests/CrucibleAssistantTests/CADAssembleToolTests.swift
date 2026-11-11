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

    private static let holeMate: JSONValue = ["kind": "concentric", "a": ["part": "block", "axis": "z"], "b": ["part": "pin", "axis": "z"]]
    private static let footMate: JSONValue = [
        "kind": "coincident", "a": ["part": "block", "face": "bottom"], "b": ["part": "pin", "face": "bottom"], "flush": true,
    ]
    /// The pin stands in the hole with its foot level with the block's.
    private static let pinInTheHole: JSONValue = [holeMate, footMate]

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
        // Dragged out of the hole in the inspector, which solves nothing.
        try store.apply(.batch([.set("pin", "x", .number(0.5)), .set("pin", "z", .number(0.3))]), origin: .user)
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

    // MARK: What the whole weighs

    private static func cube(_ id: String, material: String?, x: String = "0 mm") -> JSONValue {
        var values: [String: JSONValue] = ["x": .string(x)]
        if let material { values["material"] = .string(material) }
        return ["id": .string(id), "values": .object(values), "features": [["kind": "box", "id": "cube", "size": [10, 10, 10]]]]
    }

    @Test func aWholeOfPartsWithMaterialsSaysWhatItWeighsAndWhereItsCentreIs() async throws {
        // Cubes of 10 mm, 7.85 g of steel at x = 0 and 2.7 g of aluminium 20 mm along x: the centre is 10.118 mm along x, and 5 mm up and across.
        let outcome = await call("cad_assemble", ["parts": [Self.cube("a", material: "steel"), Self.cube("b", material: "aluminium", x: "20 mm")], "ground": "a", "mates": []])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(abs((outcome.result["mass"]?.number ?? 0) - 0.01055) < 1e-9, "\(outcome.result)")
        guard case .array(let centre)? = outcome.result["centerOfMass"], centre.count == 3 else {
            Issue.record("no centre of mass told: \(outcome.result)")
            return
        }
        let expected = [(7.85 * 5 + 2.7 * 25) / 10.55 / 1000, 0.005, 0.005]
        // The answer is rounded to ten micrometres, as every length of the tools is.
        #expect(zip(centre.map { $0.number ?? .nan }, expected).allSatisfy { abs($0 - $1) <= 5e-6 + 1e-12 }, "\(centre)")
        #expect(outcome.result["unweighed"] == nil, "\(outcome.result)")
        await builder.stop()
    }

    @Test func aPartWithNoMaterialIsNamedAsLeftOutOfTheWeight() async throws {
        let outcome = await call("cad_assemble", ["parts": [Self.cube("a", material: "steel"), Self.cube("loose", material: nil, x: "20 mm")], "ground": "a", "mates": []])
        #expect(abs((outcome.result["mass"]?.number ?? 0) - 0.00785) < 1e-9, "\(outcome.result)")
        #expect(outcome.result["unweighed"] == ["loose"], "\(outcome.result)")
        await builder.stop()
    }

    @Test func anAssemblyOfPartsWithNoMaterialTellsNoWeight() async throws {
        let outcome = await call("cad_assemble", ["parts": [Self.cube("a", material: nil), Self.cube("b", material: nil, x: "20 mm")], "ground": "a", "mates": []])
        #expect(outcome.result["error"] == nil && outcome.result["mass"] == nil && outcome.result["centerOfMass"] == nil, "\(outcome.result)")
        await builder.stop()
    }

    // MARK: cad_edit keeps an assembly assembled

    private func assembleThePin(mates: JSONValue = Self.pinInTheHole) async {
        let outcome = await call("cad_assemble", ["id": "unit", "parts": [Self.block, Self.pin], "ground": "block", "mates": mates])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
    }

    /// The answer's note on the assembly `unit`: what the solver moved, and what overlaps.
    private func note(_ outcome: ToolOutcome) -> (moved: JSONValue?, interferences: JSONValue?)? {
        guard case .array(let rows)? = outcome.result["assemblies"], rows.count == 1, rows[0]["assembly"] == "unit" else { return nil }
        return (rows[0]["moved"], rows[0]["interferences"])
    }

    @Test func addingAMateSolvesTheAssemblyAgain() async throws {
        await assembleThePin(mates: [Self.holeMate])
        let before = store.graph
        // The foot of the pin 5 mm below the block's: a gap along the outward side of the block's bottom.
        let sticking: JSONValue = [
            "kind": "distance", "a": ["part": "block", "face": "bottom"], "b": ["part": "pin", "face": "bottom"], "value": 5, "flush": true,
        ]
        let outcome = await call("cad_edit", ["ops": [["op": "addMate", "part": "unit", "mate": sticking]]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let apart = try position(of: "pin") - position(of: "block")
        #expect(simd_length(apart - [0.02, 0.01, -0.005]) < 1e-6, "\(apart)")
        let told = try #require(note(outcome), "\(outcome.result)")
        #expect(told.moved == ["pin"] && told.interferences == [], "\(outcome.result)")
        #expect(try CADAssembly.spec(of: #require(store.graph.components["unit"])).mates.count == 2)
        #expect(outcome.edits.count == 1, "\(outcome.edits)")
        _ = await call("undo", [:])
        #expect(store.graph == before, "one call, one undo")
        await builder.stop()
    }

    @Test func takingAMateOutLeavesThePartsWhereTheyAre() async throws {
        await assembleThePin()
        let outcome = await call("cad_edit", ["ops": [["op": "removeMate", "part": "unit", "mate": 1]]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let spec = try CADAssembly.spec(of: #require(store.graph.components["unit"]))
        #expect(spec.mates.count == 1 && spec.mates[0].kind == .concentric, "the foot mate is gone")
        try expectPinInTheHole()
        #expect(note(outcome)?.moved == [], "nothing had to move: \(outcome.result)")
        let again = await call("cad_edit", ["ops": [["op": "removeMate", "part": "unit", "mate": 5]]])
        #expect(again.result["error"] == "ops[0].mate: there is no mate 5; the mates are numbered 0 to 0", "\(again.result)")
        await builder.stop()
    }

    @Test func aPartThatChangesMovesTheMatedPartsAlong() async throws {
        await assembleThePin()
        let before = store.graph
        // The hole goes to x = 10 mm of the block, and the pin goes with it.
        let outcome = await call("cad_edit", ["ops": [["op": "editFeature", "part": "block", "feature": "bore", "set": ["at": [10, 10, 0]]]]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let apart = try position(of: "pin") - position(of: "block")
        #expect(simd_length(apart - [0.01, 0.01, 0]) < 1e-6, "\(apart)")
        #expect(note(outcome)?.moved == ["pin"], "\(outcome.result)")
        _ = await call("undo", [:])
        #expect(store.graph == before, "the part and the pin go back together")
        await builder.stop()
    }

    @Test func aMatedPartIsPulledBackAndTheRestFollowsTheGround() async throws {
        await assembleThePin()
        let pulled = await call("edit", ["ops": [["op": "set", "part": "pin", "values": ["x": "0.5 m"]]]])
        try expectPinInTheHole()
        #expect(note(pulled)?.moved == ["pin"], "the mates hold it, and the answer says it moved: \(pulled.result)")
        let carried = await call("edit", ["ops": [["op": "set", "part": "block", "values": ["x": "0.3 m"]]]])
        #expect(try position(of: "block").x == 0.3)
        try expectPinInTheHole()
        #expect(note(carried)?.moved == ["pin"], "\(carried.result)")
        await builder.stop()
    }

    @Test func aPartThatMatesNameCannotLeaveUntilTheMatesDo() async throws {
        await assembleThePin()
        let before = store.graph
        let refused = await call("cad_edit", ["ops": [["op": "remove", "part": "pin"]]])
        #expect(
            refused.result["error"] == "mates[0] (concentric): pin is not a part of the assembly (the parts are block)", "\(refused.result)")
        #expect(store.graph == before)
        let ops: JSONValue = [
            ["op": "remove", "part": "pin"], ["op": "removeMate", "part": "unit", "mate": 1], ["op": "removeMate", "part": "unit", "mate": 0],
        ]
        let outcome = await call("cad_edit", ["ops": ops])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(store.graph.components["pin"] == nil)
        #expect(try CADAssembly.spec(of: #require(store.graph.components["unit"])).mates.isEmpty)
        await builder.stop()
    }

    @Test func anEditOutsideAnAssemblyLeavesItsAnswerAlone() async throws {
        _ = await call("cad_build", ["parts": [Self.cube("loose")]])
        let outcome = await call("cad_edit", ["ops": [["op": "set", "part": "loose", "values": ["x": "0.2 m"]]]])
        #expect(outcome.result["error"] == nil && outcome.result["assemblies"] == nil, "\(outcome.result)")
        await builder.stop()
    }

    @Test func mateOpsNameWhatIsWrong() async throws {
        await assembleThePin()
        let before = store.graph
        func said(_ op: JSONValue) async -> String? { await call("cad_edit", ["ops": [op]]).result["error"]?.string }
        #expect(
            await said(["op": "addMate", "part": "block", "mate": Self.holeMate])
                == "ops[0].part: block is not an assembly; addMate changes the mates of one that cad_assemble made")
        #expect(await said(["op": "addMate", "part": "unit"]) == "ops[0].mate is required: {kind, a, b, …} as in cad_assemble")
        #expect(
            await said(["op": "addMate", "part": "unit", "mate": ["kind": "glue", "a": ["part": "block", "face": "top"], "b": ["part": "pin", "face": "bottom"]]])
                == "ops[0].mate.kind must be one of fixed, coincident, concentric, distance, angle")
        #expect(
            await said(["op": "addMate", "part": "unit", "mate": Self.holeMate, "at": 3])
                == "ops[0].at: the assembly has 2 mates, so at is 0 to 2")
        #expect(await said(["op": "removeMate", "part": "unit"]) == "ops[0].mate is required: the number of the mate to take out, from 0, as an error names it: mates[1]")
        #expect(
            await said(["op": "removeMate", "part": "unit", "mate": 0, "at": 1])
                == "ops[0].at is no member of removeMate; it reads mate, op, part")
        #expect(
            await said(["op": "addMate", "part": "unit", "mate": ["kind": "coincident", "a": ["part": "block", "face": "top"], "b": ["part": "ghost", "face": "bottom"]]])
                == "mates[2] (coincident): ghost is not a part of the assembly (the parts are block, pin)")
        #expect(store.graph == before)
        await builder.stop()
    }
}
