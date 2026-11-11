import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

private let engineIsThere = CADEngine.isAvailable()

/// The CAD tools over a wind-tunnel project; FreeCAD builds the solids, so the suite waits for `vendor/FreeCAD.app`.
@MainActor @Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADToolTests {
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

    private static let pad: JSONValue = ["kind": "pad", "id": "base", "sketch": ["rect": [80, 40]], "distance": 5]

    /// A plate 80 x 40 x 5 mm with a 6 mm hole, or the same with `features` of its own.
    private static func plate(_ id: String = "plate", features: [JSONValue]? = nil) -> JSONValue {
        let hole: JSONValue = ["kind": "pocket", "id": "holed", "base": "base", "sketch": ["diameter": 6, "at": [10, 20]], "distance": 5]
        return ["id": .string(id), "features": .array(features ?? [pad, hole])]
    }

    /// A block 100 x 60 x 40 mm whose sizes are its own numbers.
    private static let block: JSONValue = [
        [
            "id": "block",
            "parameters": [["name": "w", "unit": "mm", "value": 100], ["name": "d", "unit": "mm", "value": 60], ["name": "t", "unit": "mm", "value": 40]],
            "features": [["kind": "pad", "id": "base", "sketch": ["rect": ["w", "d"]], "distance": "t"]],
        ]
    ]

    private func solid(_ outcome: ToolOutcome, _ index: Int = 0) -> JSONValue? {
        guard case .array(let rows)? = outcome.result["parts"], rows.indices.contains(index) else { return nil }
        return rows[index]["solid"]
    }

    private func close(_ found: Double?, _ wanted: Double, within share: Double = 1e-3) -> Bool {
        abs((found ?? .nan) - wanted) <= share * wanted
    }

    @Test func buildsAPlateWithAHoleInOneCall() async throws {
        let before = store.graph
        let outcome = await call("cad_build", ["parts": [Self.plate()]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let row = try #require(solid(outcome), "\(outcome.result)")
        #expect(close(row["volume"]?.number, (80 * 40 * 5 - Double.pi * 9 * 5) * 1e-9))
        #expect(row["size"] == [0.08, 0.04, 0.005] && row["faces"]?.number == 7 && row["valid"] == true && row["diagnosis"] == nil)
        #expect(store.graph.components["plate"]?.kind == "cad_part" && store.graph.components["plate"]?.parent == "tunnel")
        #expect(outcome.edits.count == 1 && outcome.edits[0].note?.contains("1") == true, "\(outcome.edits)")
        _ = await call("undo", [:])
        #expect(store.graph == before, "one call, one undo")
        await builder.stop()
    }

    @Test func aPartIsToldToBeLeftWholeByASectionAsItsMaterialIsToldTheMaterial() async throws {
        let rod: JSONValue = ["kind": "cylinder", "id": "rod", "diameter": 8, "height": 30]
        let outcome = await call("cad_build", ["parts": [["id": "shaft", "values": ["section": "whole"], "features": [rod]], ["id": "pin", "features": [rod]]]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(store.graph.components["shaft"].map(CADPart.isLeftWhole) == true)
        #expect(store.graph.components["pin"].map(CADPart.isLeftWhole) == false, "a part that says nothing is cut")
        await builder.stop()
    }

    @Test func buildsAKeyAndABearingByTheirStandardSizes() async throws {
        let parts: JSONValue = [
            ["id": "key", "features": [["kind": "key", "id": "k", "shaft": 20, "length": 30]]],
            ["id": "bearing", "features": [["kind": "bearing", "id": "b", "designation": "6204"]]],
        ]
        let outcome = await call("cad_build", ["parts": parts])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let key = try #require(solid(outcome, 0), "\(outcome.result)"), bearing = try #require(solid(outcome, 1), "\(outcome.result)")
        // A shaft of 20 mm takes a key of 6 by 6, rounded at the ends; a 6204 is 20 inside, 47 outside and 14 wide.
        #expect(close(key["volume"]?.number, (6 * 24 + Double.pi * 9) * 6 * 1e-9), "\(key)")
        #expect(close(bearing["volume"]?.number, Double.pi / 4 * (47 * 47 - 20 * 20) * 14 * 1e-9), "\(bearing)")
        let refused = await call("cad_build", ["parts": [["id": "b", "features": [["kind": "bearing", "id": "b", "designation": "7000"]]]]])
        #expect(refused.result["error"]?.string?.contains("no bearing 7000") == true, "\(refused.result)")
        await builder.stop()
    }

    @Test func theAnswerListsTheVolumeAndSizeAfterEachStep() async throws {
        let outcome = await call("cad_build", ["parts": [Self.plate()]])
        let row = try #require(solid(outcome), "\(outcome.result)")
        guard case .array(let steps)? = row["steps"], steps.count == 2 else {
            Issue.record("two steps expected: \(row["steps"] ?? "none")")
            return
        }
        #expect(steps[0]["id"] == "base" && steps[0]["kind"] == "pad" && close(steps[0]["volume"]?.number, 80 * 40 * 5 * 1e-9), "\(steps[0])")
        #expect(steps[1]["id"] == "holed" && steps[1]["kind"] == "pocket" && close(steps[1]["volume"]?.number, (80 * 40 * 5 - Double.pi * 9 * 5) * 1e-9), "\(steps[1])")
        #expect(steps[1]["size"] == [0.08, 0.04, 0.005], "\(steps[1])")
        await builder.stop()
    }

    @Test func aPocketThatMissesTheBodyIsNamedInTheAnswer() async throws {
        let hole: JSONValue = ["kind": "pocket", "id": "holed", "base": "base", "sketch": ["diameter": 6, "at": [500, 20]], "distance": 5]
        let outcome = await call("cad_build", ["parts": [Self.plate(features: [Self.pad, hole])]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let row = try #require(solid(outcome), "\(outcome.result)")
        guard case .array(let diagnosis)? = row["diagnosis"], diagnosis.count == 1, let words = diagnosis[0].string else {
            Issue.record("one diagnosis expected: \(row["diagnosis"] ?? "none")")
            return
        }
        #expect(words.hasPrefix("noEffect:") && words.contains("'holed' (pocket) removed nothing from 'base'"), "\(words)")
        await builder.stop()
    }

    @Test func partsThatDoNotTouchAreNamedInTheAnswer() async throws {
        let features: [JSONValue] = [
            ["kind": "box", "id": "one", "size": [10, 10, 10]], ["kind": "box", "id": "two", "size": [10, 10, 10], "at": [50, 0, 0]],
            ["kind": "union", "id": "both", "base": "one", "tool": "two"],
        ]
        let outcome = await call("cad_build", ["parts": [Self.plate("pair", features: features)]])
        let row = try #require(solid(outcome), "\(outcome.result)")
        guard case .array(let diagnosis)? = row["diagnosis"], diagnosis.count == 1, let words = diagnosis[0].string else {
            Issue.record("one diagnosis expected: \(row["diagnosis"] ?? "none")")
            return
        }
        #expect(words.hasPrefix("separateSolids:") && words.contains("2 solids"), "\(words)")
        #expect(row["solids"]?.number == 2, "\(row)")
        await builder.stop()
    }

    @Test func aBoltCircleIsOneHoleRepeatedByACircularArray() async throws {
        let features: [JSONValue] = [
            ["kind": "pad", "id": "disc", "distance": 6, "sketch": ["circle": 40]],
            ["kind": "cylinder", "id": "hole", "diameter": 5, "height": 6, "at": [30, 0, 0]],
            ["kind": "circular_array", "id": "holes", "base": "hole", "count": 5, "axis": "z"],
            ["kind": "cut", "id": "flange", "base": "disc", "tool": "holes"],
        ]
        let outcome = await call("cad_build", ["parts": [Self.plate("flange", features: features)]])
        let row = try #require(solid(outcome), "\(outcome.result)")
        #expect(close(row["volume"]?.number, (Double.pi * 1600 * 6 - 5 * Double.pi * 6.25 * 6) * 1e-9))
        #expect(row["valid"] == true && row["faces"]?.number == 3 + 5, "two faces and the rim, and the wall of each hole")
        // A mistake in an array is named where it is.
        let missing: [JSONValue] = [["kind": "linear_array", "id": "row", "base": "hole", "count": 3]]
        let refused = await call("cad_build", ["parts": [Self.plate("bad", features: missing)]])
        #expect(refused.result["error"]?.string?.contains("parts[0].features[0].step is required for a linear_array") == true, "\(refused.result)")
        await builder.stop()
    }

    @Test func aShellMakesACupAndAWallThatDoesNotFitIsNamed() async throws {
        let can: JSONValue = ["kind": "cylinder", "id": "can", "diameter": 60, "height": 80]
        let cup: [JSONValue] = [can, ["kind": "shell", "id": "cup", "base": "can", "distance": 3, "faces": ["top"]]]
        let outcome = await call("cad_build", ["parts": [Self.plate("cup", features: cup)]])
        let row = try #require(solid(outcome), "\(outcome.result)")
        #expect(close(row["volume"]?.number, Double.pi * (30 * 30 * 80 - 27 * 27 * 77) * 1e-9), "\(row)")
        #expect(row["valid"] == true && row["diagnosis"] == nil, "\(row)")
        let before = store.graph
        let thick: [JSONValue] = [can, ["kind": "shell", "id": "cup", "base": "can", "distance": 40, "faces": ["top"]]]
        let refused = await call("cad_build", ["parts": [Self.plate("thick", features: thick)]])
        let why = try #require(refused.result["error"]?.string, "\(refused.result)")
        #expect(why.hasPrefix("parts[0].features[1] (cup): ") && why.contains("thinner wall"), "\(why)")
        #expect(store.graph == before)
        await builder.stop()
    }

    @Test func aBrokenFeatureIsNamedAndNothingIsKept() async throws {
        let before = store.graph
        // Two radii for one circle: only FreeCAD finds out that the sketch cannot be solved.
        let contradiction: JSONValue = [
            "elements": [["kind": "circle", "points": [[10, 20]], "radius": 3]],
            "constraints": [
                ["kind": "radius", "first": ["element": 0, "point": 0], "value": 3], ["kind": "radius", "first": ["element": 0, "point": 0], "value": 4],
            ],
        ]
        let bad: JSONValue = ["kind": "pocket", "id": "bad", "base": "base", "sketch": contradiction, "distance": 5]
        let outcome = await call("cad_build", ["parts": [Self.plate(), Self.plate("other", features: [Self.pad, bad])]])
        let message = try #require(outcome.result["error"]?.string, "\(outcome.result)")
        #expect(message.hasPrefix("parts[1].features[1] (bad): overConstrained: "), "\(message)")
        #expect(store.graph == before, "the first part is not kept either")
        await builder.stop()
    }

    @Test func mistakesAreNamedBeforeFreeCADIsAsked() async throws {
        func error(_ parts: JSONValue) async -> String? { await call("cad_build", ["parts": parts]).result["error"]?.string }
        #expect(await error([["features": [["kind": "pad", "id": "base", "sketch": ["rect": [80, 40]]]]]]) == "parts[0].features[0].distance is required for a pad")
        #expect(await error([["features": [["kind": "cut", "id": "c", "base": "nothing", "tool": "x"]]]]) == "parts[0]: feature c builds on nothing, which no feature before it makes")
        #expect(await error([["id": "p"]])?.hasPrefix("parts[0].features must be a list of features") == true)
        #expect(await error([["features": [["kind": "box", "id": "b", "size": [1, 2, 3]]], "size": 4]])?.contains("parts[0].size is no member of a part") == true)
        await builder.stop()
    }

    @Test func ownNumbersAndFormulasDriveTheFeatures() async throws {
        let built = await call("cad_build", ["parts": Self.block])
        #expect(close(solid(built)?["volume"]?.number, 100 * 60 * 40 * 1e-9), "\(built.result)")
        let wider = await call("cad_edit", ["ops": [["op": "set", "part": "block", "values": ["w": "150 mm"]]]])
        #expect(wider.result["error"] == nil, "\(wider.result)")
        #expect(close(solid(wider)?["volume"]?.number, 150 * 60 * 40 * 1e-9), "\(wider.result)")
        await builder.stop()
    }

    @Test func featuresAreAddedEditedAndRemovedAllOrNothing() async throws {
        _ = await call("cad_build", ["parts": [Self.plate()]])
        let exact = { (holes: Int, diameter: Double) in (80 * 40 * 5 - Double(holes) * Double.pi * diameter * diameter / 4 * 5) * 1e-9 }

        let added = await call("cad_edit", ["ops": [
            ["op": "addFeature", "part": "plate", "feature": ["kind": "pocket", "id": "second", "base": "holed", "sketch": ["diameter": 6, "at": [30, 20]], "distance": 5]]
        ]])
        #expect(added.result["error"] == nil && close(solid(added)?["volume"]?.number, exact(2, 6)), "\(added.result)")

        let wider = await call("cad_edit", ["ops": [["op": "editFeature", "part": "plate", "feature": "second", "set": ["sketch": ["diameter": 10, "at": [30, 20]]]]]])
        #expect(close(solid(wider)?["volume"]?.number, exact(1, 6) - Double.pi * 25 * 5 * 1e-9), "\(wider.result)")

        let before = store.graph
        let broken = await call("cad_edit", ["ops": [
            ["op": "removeFeature", "part": "plate", "feature": "second"],
            ["op": "addFeature", "part": "plate", "feature": ["kind": "cut", "id": "none", "base": "holed", "tool": "nothing"]],
        ]])
        #expect(broken.result["error"]?.string == "ops[1]: feature none builds on nothing, which no feature before it makes", "\(broken.result)")
        #expect(store.graph == before, "the first op is not kept either")

        let removed = await call("cad_edit", ["ops": [["op": "removeFeature", "part": "plate", "feature": "second"]]])
        #expect(close(solid(removed)?["volume"]?.number, exact(1, 6)), "\(removed.result)")
        _ = await call("undo", [:])
        _ = await call("undo", [:])
        _ = await call("undo", [:])
        #expect(try CADPart.recipe(of: try #require(store.graph.components["plate"])).features.map(\.id) == ["base", "holed"], "each call undoes as one")
        await builder.stop()
    }

    @Test func aFeatureThatDoesNotBuildIsNamedAndKeepsTheModel() async throws {
        _ = await call("cad_build", ["parts": [Self.plate()]])
        let before = store.graph
        let outcome = await call("cad_edit", ["ops": [
            ["op": "editFeature", "part": "plate", "feature": "holed", "set": ["sketch": ["elements": [["kind": "circle", "points": [[10, 20]], "radius": 3]],
                "constraints": [["kind": "radius", "first": ["element": 0, "point": 0], "value": 3], ["kind": "radius", "first": ["element": 0, "point": 0], "value": 4]]]]]
        ]])
        #expect(outcome.result["error"]?.string?.hasPrefix("plate.features[1] (holed): overConstrained: ") == true, "\(outcome.result)")
        #expect(store.graph == before)
        await builder.stop()
    }

    @Test func theSceneBuildsWhatWasChangedWithEditInstead() async throws {
        _ = await call("cad_build", ["parts": Self.block])
        let edited = await call("edit", ["ops": [["op": "set", "part": "block", "values": ["w": "200 mm"]]]])
        #expect(edited.result["error"] == nil && edited.result["warning"] == nil, "\(edited.result)")
        guard case .array(let rows)? = edited.result["parts"], let volume = rows.first?["volume"]?.number else {
            Issue.record("no measured volume in \(edited.result)")
            return
        }
        #expect(close(volume, 200 * 60 * 40 * 1e-9, within: 0.02), "\(volume)")
        await builder.stop()
    }
}

/// What the model is offered: the CAD tools only where FreeCAD can answer them.
@MainActor @Suite struct CADToolOfferTests {
    private func names(_ cad: CADPartBuilder?) -> Set<String> {
        Set(ToolBox(store: ProjectStore(registry: FlowKinds.registry), presets: [], library: nil, runner: nil, cad: cad).specs.map(\.name))
    }

    @Test func theToolsAreOfferedWithABuilderOnly() {
        #expect(names(nil).isDisjoint(with: ["cad_build", "cad_edit"]))
        #expect(names(CADPartBuilder()).isSuperset(of: ["cad_build", "cad_edit", "build", "edit"]))
    }

    @Test func editReadsTheFeatureVerbsOnlyWithABuilder() async throws {
        let store = ProjectStore(registry: FlowKinds.registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        let without = ToolBox(store: store, presets: [], library: nil, runner: nil)
        let refused = await without.call(ToolCall(id: "c", name: "edit", arguments: ["ops": [["op": "addFeature", "part": "tunnel"]]]), turn: UUID())
        #expect(refused.result["error"]?.string == "ops[0].op: no op addFeature; the ops are set, remove, duplicate, move, place")
        let with = ToolBox(store: store, presets: [], library: nil, runner: nil, cad: CADPartBuilder())
        let notAPart = await with.call(ToolCall(id: "c", name: "edit", arguments: ["ops": [["op": "addFeature", "part": "tunnel"]]]), turn: UUID())
        #expect(notAPart.result["error"]?.string?.hasPrefix("ops[0].part: tunnel is a wind_tunnel, not a CAD part") == true, "\(notAPart.result)")
    }
}
