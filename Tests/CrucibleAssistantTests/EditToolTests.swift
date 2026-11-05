import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

@MainActor @Suite(.serialized) struct EditToolTests {
    let probe: SceneProbe

    init() throws { probe = try SceneProbe() }

    private static func shape(
        _ id: ComponentID, _ kind: String = "box", parent: ComponentID = "tunnel", name: String? = nil, values: [ParamKey: ParamValue] = [:]
    ) -> Component {
        Component(id: id, kind: kind, name: name ?? id.raw, parent: parent, values: values)
    }

    private static func unit(at z: Double, x: Double = 0, y: Double = 0, size: Double = 1) -> [ParamKey: ParamValue] {
        ["x": .number(x), "y": .number(y), "z": .number(z), "sizeX": .number(size), "sizeY": .number(size), "sizeZ": .number(size)]
    }

    private func project(measuring: Bool = true, _ shapes: [Component] = []) throws -> (ProjectStore, ToolBox) {
        let store = ProjectStore(registry: FlowKinds.registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        for shape in shapes { try store.apply(.add(shape), origin: .user) }
        return (store, ToolBox(store: store, presets: [], library: nil, runner: nil, scene: measuring ? probe : nil))
    }

    private func call(_ tools: ToolBox, _ name: String, _ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID())
    }

    private func edit(_ tools: ToolBox, _ ops: JSONValue) async -> ToolOutcome { await call(tools, "edit", ["ops": ops]) }

    private func number(_ store: ProjectStore, _ id: ComponentID, _ key: ParamKey) -> Double? {
        guard case .number(let value)? = store.graph.value(of: id, key: key, registry: store.registry) else { return nil }
        return value
    }

    private func near(_ value: Double?, _ expected: Double, within tolerance: Double = 1e-3) -> Bool {
        abs((value ?? .nan) - expected) <= tolerance
    }

    /// The tight box of a part in the world, measured the way the scene tool does.
    private func world(_ store: ProjectStore, _ id: ComponentID) throws -> AABB {
        let extents = try probe.extents(store.graph, registry: store.registry)
        return try #require(extents[id]).bounds
    }

    private func list(_ outcome: ToolOutcome, _ member: String) -> [JSONValue] {
        guard case .array(let rows)? = outcome.result[member] else { return [] }
        return rows
    }

    private func names(_ value: JSONValue?) -> Set<String> {
        guard case .array(let items)? = value else { return [] }
        return Set(items.compactMap(\.string))
    }

    // MARK: set

    @Test func manyChangesOneUndo() async throws {
        let (store, tools) = try project([
            Self.shape("body", values: Self.unit(at: 0.5)),
            Self.shape("ball", "sphere", values: ["x": .number(3), "z": .number(0.5), "radius": .number(0.5)]),
        ])
        let before = store.graph
        let outcome = await edit(tools, [
            ["op": "set", "part": "body", "values": ["sizeX": "2 m"], "name": "Корпус"],
            ["op": "set", "part": "ball", "values": ["radius": "20 cm", "z": "0.2 m"]],
            ["op": "set", "part": "body", "formulas": ["sizeY": "sizeX / 4"]],
        ])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(number(store, "body", "sizeX") == 2 && number(store, "body", "sizeY") == 0.5 && near(number(store, "ball", "radius"), 0.2, within: 1e-9))
        #expect(store.graph.components["body"]?.name == "Корпус")
        #expect(store.graph.components["body"]?.formulas["sizeY"]?.text == "sizeX / 4")
        #expect(outcome.edits.count == 1 && outcome.edits[0].note?.contains("3") == true, "\(outcome.edits)")
        _ = await call(tools, "undo", [:])
        #expect(store.graph == before)
    }

    @Test func setWritesFormulasOwnNumbersAndSketches() async throws {
        let (store, tools) = try project([Self.shape("plate", values: ["sizeX": .number(2)]), Self.shape("angle", "extrude")])
        let outcome = await edit(tools, [
            ["op": "set", "part": "plate", "parameters": [["name": "ratio", "unit": "1", "value": "0.25"]], "formulas": ["sizeY": "sizeX * ratio"]],
            ["op": "set", "part": "angle", "profile": ["points": [[0, 0], [100, 0], [100, 20], [20, 20], [20, 100], [0, 100]], "unit": "mm"]],
        ])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(number(store, "plate", "sizeY") == 0.5 && store.graph.components["plate"]?.custom.map(\.key.raw) == ["ratio"])
        guard case .points(let points)? = store.graph.value(of: "angle", key: "profile", registry: store.registry) else {
            Issue.record("no sketch")
            return
        }
        #expect(points.count == 6 && near(points[1].x, 0.1, within: 1e-12))
        // An empty formula frees the number and keeps what it computed; a plain value drops a formula too.
        let freed = await edit(tools, [["op": "set", "part": "plate", "formulas": ["sizeY": ""]]])
        #expect(freed.result["error"] == nil && store.graph.components["plate"]?.formulas["sizeY"] == nil && number(store, "plate", "sizeY") == 0.5)
        _ = await edit(tools, [["op": "set", "part": "plate", "formulas": ["sizeZ": "sizeX / 10"]], ["op": "set", "part": "plate", "values": ["sizeZ": "3 cm"]]])
        #expect(store.graph.components["plate"]?.formulas["sizeZ"] == nil && number(store, "plate", "sizeZ") == 0.03)
    }

    @Test func aFailingOpChangesNothing() async throws {
        let (store, tools) = try project([Self.shape("a"), Self.shape("b")])
        let before = store.graph
        func failure(_ ops: JSONValue) async -> String {
            let outcome = await edit(tools, ops)
            #expect(store.graph == before && outcome.edits.isEmpty, "\(outcome.result)")
            return outcome.result["error"]?.string ?? ""
        }
        let value = await failure([["op": "set", "part": "a", "values": ["sizeX": "2 m"]], ["op": "set", "part": "b", "values": ["sizeX": "wide"]]])
        #expect(value.contains("ops[1].values.sizeX") && value.contains("not a number"), "\(value)")
        let range = await failure([["op": "set", "part": "a", "values": ["sizeX": "-1 m"]]])
        #expect(range.contains("ops[0].values.sizeX") && range.contains("within"), "\(range)")
        let part = await failure([["op": "set", "part": "a", "values": ["sizeX": 1]], ["op": "set", "part": "ghost", "values": ["sizeX": 1]]])
        #expect(part.contains("ops[1].part") && part.contains("ghost") && part.contains("a, b"), "\(part)")
        let verb = await failure([["op": "explode", "part": "a"]])
        #expect(verb.contains("ops[0].op") && verb.contains("duplicate"), "\(verb)")
        let member = await failure([["op": "set", "part": "a", "position": [0, 0, 1]]])
        #expect(member.contains("ops[0].position") && member.contains("values"), "\(member)")
        let lost = await failure([["op": "place", "part": "a", "z": 1]])
        #expect(lost.contains("ops[0].z"), "\(lost)")
        let idle = await failure([["op": "set", "part": "a"]])
        #expect(idle.contains("ops[0]") && idle.contains("nothing"), "\(idle)")
        #expect(await failure([]).contains("ops"))
        #expect(await failure("remove a").contains("ops"))
        #expect(await failure(["remove a"]).contains("ops[0]"))
    }

    @Test func aParameterBesideValuesIsTakenAndADiameterIsHalved() async throws {
        let (store, tools) = try project([Self.shape("a"), Self.shape("rod", "cylinder", values: ["radius": .number(0.5), "length": .number(1)])])
        let outcome = await edit(tools, [["op": "set", "part": "a", "sizeX": "2 m"], ["op": "set", "part": "rod", "diameter": "8 cm"]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(number(store, "a", "sizeX") == 2 && number(store, "rod", "radius") == 0.04)
    }

    // MARK: remove, duplicate, move

    @Test func removeTakesTheSubtree() async throws {
        let (store, tools) = try project([
            Self.shape("plate"),
            Self.shape("hole", "cylinder", parent: "plate", values: ["mode": .choice("cut")]),
            Self.shape("bolt", "cylinder", parent: "plate"),
            Self.shape("other", "sphere", values: ["x": .number(5)]),
        ])
        let before = store.graph
        let outcome = await edit(tools, [["op": "remove", "part": "plate"]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(Set(store.graph.components.keys.map(\.raw)) == ["tunnel", "other"])
        #expect(names(list(outcome, "ops").first?["removed"]) == ["plate", "hole", "bolt"], "\(outcome.result)")
        _ = await call(tools, "undo", [:])
        #expect(store.graph == before)
    }

    @Test func removeKeepsToTheShapes() async throws {
        let (store, tools) = try project([Self.shape("a")])
        let before = store.graph
        let outcome = await edit(tools, [["op": "remove", "part": "tunnel"]])
        #expect(outcome.result["error"]?.string?.contains("ops[0].part") == true && outcome.result["error"]?.string?.contains("not a shape") == true, "\(outcome.result)")
        #expect(store.graph == before)
    }

    @Test func aFormulaThatNeedsARemovedPartNamesBoth() async throws {
        let (store, tools) = try project([Self.shape("axle", "cylinder"), Self.shape("wheel", "sphere")])
        try store.apply(.setFormula("wheel", "x", Formula("axle.x * 2")), origin: .user)
        let before = store.graph
        let outcome = await edit(tools, [["op": "remove", "part": "axle"]])
        let words = outcome.result["error"]?.string ?? ""
        #expect(words.contains("ops[0]") && words.contains("wheel.x") && words.contains("axle"), "\(words)")
        #expect(store.graph == before)
    }

    @Test func duplicateCopiesChildrenWithNewIds() async throws {
        let (store, tools) = try project([
            Self.shape("wheel", "cylinder", name: "Колесо", values: ["radius": .number(0.3), "length": .number(0.2), "x": .number(1), "y": .number(0.8), "z": .number(0.3)]),
            Self.shape("wheel_hub", "cylinder", parent: "wheel", name: "Втулка", values: ["radius": .number(0.05), "length": .number(0.3), "mode": .choice("cut")]),
            Self.shape("bolt", "sphere", parent: "wheel", name: "Болт"),
            Self.shape("marker", "sphere", values: ["x": .number(9), "radius": .number(0.04)]),
        ])
        try store.apply(.setFormula("wheel_hub", "radius", Formula("wheel.radius / 4")), origin: .user)
        try store.apply(.setFormula("bolt", "radius", Formula("marker.radius")), origin: .user)
        let outcome = await edit(tools, [["op": "duplicate", "part": "wheel", "id": "wheel_rl", "values": ["y": "-0.8 m"]]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let graph = store.graph
        // The part parts of the copy take the copy's id as their prefix.
        #expect(Set(graph.subtree(of: "wheel_rl").map(\.raw)) == ["wheel_rl", "wheel_rl_hub", "wheel_rl_bolt"], "\(graph.components.keys.map(\.raw).sorted())")
        #expect(graph.components["wheel_rl"]?.parent == "tunnel" && graph.components["wheel_rl_hub"]?.parent == "wheel_rl")
        #expect(number(store, "wheel_rl", "y") == -0.8 && number(store, "wheel_rl", "x") == 1 && number(store, "wheel", "y") == 0.8)
        #expect(graph.components["wheel_rl"]?.name == "Колесо 2" && graph.components["wheel_rl_hub"]?.name == "Втулка")
        // A formula between copied parts follows the copy; one that reads something outside still reads it.
        #expect(graph.components["wheel_rl_hub"]?.formulas["radius"]?.text == "wheel_rl.radius / 4")
        #expect(graph.components["wheel_hub"]?.formulas["radius"]?.text == "wheel.radius / 4")
        #expect(graph.components["wheel_rl_bolt"]?.formulas["radius"]?.text == "marker.radius")
        #expect(names(list(outcome, "ops").first?["made"]) == ["wheel_rl", "wheel_rl_hub", "wheel_rl_bolt"])
        #expect(outcome.edits.count == 1)
        _ = await call(tools, "undo", [:])
        #expect(store.graph.components["wheel_rl"] == nil && store.graph.components["wheel"] != nil)
    }

    @Test func duplicatesGetNumberedIdsAndNames() async throws {
        let (store, tools) = try project([Self.shape("leg", "cylinder", name: "Ножка")])
        let outcome = await edit(tools, [
            ["op": "duplicate", "part": "leg"], ["op": "duplicate", "part": "leg"], ["op": "duplicate", "part": "leg_2"],
            ["op": "duplicate", "part": "leg", "id": "left leg", "name": "Ножка слева"],
        ])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(Set(store.graph.components.keys.map(\.raw)) == ["tunnel", "leg", "leg_2", "leg_3", "leg_4", "left_leg"], "\(store.graph.components.keys.map(\.raw).sorted())")
        #expect(store.graph.components["leg_2"]?.name == "Ножка 2" && store.graph.components["leg_3"]?.name == "Ножка 3")
        #expect(store.graph.components["leg_4"]?.name == "Ножка 4" && store.graph.components["left_leg"]?.name == "Ножка слева")
    }

    @Test func duplicateCanGoIntoAnotherParent() async throws {
        let (store, tools) = try project([Self.shape("plate"), Self.shape("bolt", "sphere", values: ["x": .number(4)])])
        let outcome = await edit(tools, [["op": "duplicate", "part": "bolt", "into": "plate"]])
        #expect(outcome.result["error"] == nil && store.graph.components["bolt_2"]?.parent == "plate" && store.graph.components["bolt"]?.parent == "tunnel", "\(outcome.result)")
    }

    @Test func moveReparents() async throws {
        let (store, tools) = try project([
            Self.shape("plate"), Self.shape("bolt", "sphere", values: ["x": .number(4)]), Self.shape("pin", "cylinder", parent: "plate"),
        ])
        let before = store.graph
        let outcome = await edit(tools, [["op": "move", "part": "bolt", "into": "plate"], ["op": "move", "part": "pin"]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(store.graph.components["bolt"]?.parent == "plate" && store.graph.components["pin"]?.parent == "tunnel")
        // Its numbers stay what they were, now read in the new parent.
        #expect(number(store, "bolt", "x") == 4)
        _ = await call(tools, "undo", [:])
        #expect(store.graph == before)
        let ghost = await edit(tools, [["op": "move", "part": "bolt", "into": "nowhere"]])
        #expect(ghost.result["error"]?.string?.contains("ops[0].into") == true, "\(ghost.result)")
        let loop = await edit(tools, [["op": "move", "part": "plate", "into": "pin"]])
        #expect(loop.result["error"]?.string?.contains("ops[0]") == true && loop.result["error"]?.string?.contains("inside") == true, "\(loop.result)")
        #expect(store.graph == before)
    }

    // MARK: place

    @Test func placeOnFloorTouchesZero() async throws {
        let (store, tools) = try project([Self.shape("body", values: ["x": .number(1), "z": .number(2), "sizeX": .number(2), "sizeY": .number(1), "sizeZ": .number(1)])])
        let outcome = await edit(tools, [["op": "place", "part": "body", "on": "floor"]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let found = try world(store, "body")
        #expect(near(found.min.z, 0) && near(found.max.z, 1), "\(found)")
        #expect(near(number(store, "body", "z"), 0.5) && number(store, "body", "x") == 1)
        let row = try #require(list(outcome, "parts").first { $0["id"] == "body" })
        guard case .array(let low)? = row["min"] else {
            Issue.record("no box in \(row)")
            return
        }
        #expect(near(low[2].number, 0), "\(low)")
    }

    @Test func placeOnAnotherPartStacksAndCentres() async throws {
        let (store, tools) = try project([
            Self.shape("base", values: ["z": .number(0.5), "sizeX": .number(2), "sizeY": .number(2), "sizeZ": .number(1)]),
            Self.shape("cap", values: Self.unit(at: 5, x: 3, y: 2, size: 0.5)),
            Self.shape("lid", values: Self.unit(at: 7, x: -4, y: 1, size: 0.5)),
        ])
        let outcome = await edit(tools, [
            ["op": "place", "part": "cap", "on": "base", "center": true],
            ["op": "place", "part": "lid", "on": "base"],
        ])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let (cap, lid) = (try world(store, "cap"), try world(store, "lid"))
        #expect(near(cap.min.z, 1) && near(cap.center.x, 0) && near(cap.center.y, 0), "\(cap)")
        // Without center only the height changes.
        #expect(near(lid.min.z, 1) && near(lid.center.x, -4) && near(lid.center.y, 1), "\(lid)")
    }

    @Test func placeAgainstTouchesTheFace() async throws {
        let (store, tools) = try project([
            Self.shape("wall", values: ["z": .number(0.5), "sizeX": .number(2), "sizeY": .number(2), "sizeZ": .number(1)]),
            Self.shape("post", values: Self.unit(at: 0.5, x: 5, y: 0.3)),
        ])
        let first = await edit(tools, [["op": "place", "part": "post", "against": "wall", "side": "+x", "gap": "1 cm"]])
        #expect(first.result["error"] == nil, "\(first.result)")
        var found = try world(store, "post")
        #expect(near(found.min.x, 1.01) && near(found.center.y, 0.3) && near(found.center.z, 0.5), "\(found)")
        // The words for a direction work too: upstream is -x, below is -z.
        let second = await edit(tools, [["op": "place", "part": "post", "against": "wall", "side": "upstream"]])
        #expect(second.result["error"] == nil, "\(second.result)")
        found = try world(store, "post")
        #expect(near(found.max.x, -1), "\(found)")
        let third = await edit(tools, [["op": "place", "part": "post", "against": "wall", "side": "below", "center": true]])
        found = try world(store, "post")
        #expect(third.result["error"] == nil && near(found.max.z, 0) && near(found.center.x, 0) && near(found.center.y, 0), "\(third.result) \(found)")
        let sideless = await edit(tools, [["op": "place", "part": "post", "against": "wall"]])
        #expect(sideless.result["error"]?.string?.contains("ops[0]") == true && sideless.result["error"]?.string?.contains("side") == true, "\(sideless.result)")
    }

    @Test func placeInsideARotatedParent() async throws {
        // Turned a quarter about x, the frame's y points up the world: a child that is to come down has to move in y.
        let (store, tools) = try project([
            Self.shape("frame", values: ["z": .number(5), "rx": .number(.pi / 2), "sizeX": .number(2), "sizeY": .number(2), "sizeZ": .number(2)]),
            Self.shape("wheel", "sphere", parent: "frame", values: ["radius": .number(0.2)]),
        ])
        let outcome = await edit(tools, [["op": "place", "part": "wheel", "on": "floor"]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let found = try world(store, "wheel")
        #expect(near(found.min.z, 0), "\(found)")
        #expect(near(number(store, "wheel", "y"), -4.8) && number(store, "wheel", "z") == 0 && number(store, "wheel", "x") == 0)
    }

    @Test func placeMovesWhatIsAddedToThePart() async throws {
        let (store, tools) = try project([
            Self.shape("plate", values: ["z": .number(3), "sizeX": .number(2), "sizeY": .number(2), "sizeZ": .number(0.2)]),
            Self.shape("bolt", "cylinder", parent: "plate", values: ["radius": .number(0.05), "length": .number(1), "z": .number(-0.5)]),
        ])
        let outcome = await edit(tools, [["op": "place", "part": "plate", "on": "floor"]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        // The part reaches as far as what is added to it, so the bolt touches the floor and the plate is a metre up.
        #expect(near(try world(store, "bolt").min.z, 0) && near(number(store, "plate", "z"), 1))
    }

    @Test func placeRefusesWhatItCannotDo() async throws {
        let (store, tools) = try project([
            Self.shape("body", values: Self.unit(at: 2)),
            Self.shape("bolt", "cylinder", parent: "body"),
            Self.shape("gone", values: Self.unit(at: 6)),
            Self.shape("eraser", parent: "gone", values: ["sizeX": .number(3), "sizeY": .number(3), "sizeZ": .number(3), "mode": .choice("cut")]),
        ])
        try store.apply(.setFormula("body", "z", Formula("sizeZ * 2")), origin: .user)
        let before = store.graph
        func failure(_ op: JSONValue) async -> String {
            let outcome = await edit(tools, [op])
            #expect(store.graph == before && outcome.edits.isEmpty, "\(outcome.result)")
            return outcome.result["error"]?.string ?? ""
        }
        let formula = await failure(["op": "place", "part": "body", "on": "floor"])
        #expect(formula.contains("ops[0]") && formula.contains("z") && formula.contains("formula") && formula.contains("formulas"), "\(formula)")
        let inside = await failure(["op": "place", "part": "body", "on": "bolt"])
        #expect(inside.contains("ops[0].on") && inside.contains("inside"), "\(inside)")
        let empty = await failure(["op": "place", "part": "gone", "on": "floor"])
        #expect(empty.contains("ops[0].part") && empty.contains("nothing"), "\(empty)")
        let both = await failure(["op": "place", "part": "body", "on": "floor", "against": "gone", "side": "+x"])
        #expect(both.contains("ops[0]") && both.contains("on") && both.contains("against"), "\(both)")
        let direction = await failure(["op": "place", "part": "body", "against": "gone", "side": "sideways"])
        #expect(direction.contains("ops[0].side") && direction.contains("+x"), "\(direction)")
        let centre = await failure(["op": "place", "part": "body", "on": "floor", "center": true])
        #expect(centre.contains("ops[0].center"), "\(centre)")
    }

    @Test func placeNeedsMeasuring() async throws {
        let (store, tools) = try project(measuring: false, [Self.shape("body", values: Self.unit(at: 2))])
        let placed = await edit(tools, [["op": "place", "part": "body", "on": "floor"]])
        #expect(placed.result["error"]?.string?.contains("not available") == true, "\(placed.result)")
        // Everything else works without eyes, and the answer says it could not measure.
        let set = await edit(tools, [["op": "set", "part": "body", "values": ["z": "3 m"]]])
        #expect(set.result["error"] == nil && number(store, "body", "z") == 3, "\(set.result)")
        #expect(set.result["warning"]?.string?.contains("edited, but") == true, "\(set.result)")
    }

    // MARK: the answer

    @Test func theAnswerSaysWhereThePartsStandNow() async throws {
        let (_, tools) = try project([
            Self.shape("body", values: Self.unit(at: 0.5)),
            Self.shape("ball", "sphere", values: ["x": .number(3), "z": .number(0.5), "radius": .number(0.5)]),
        ])
        let outcome = await edit(tools, [["op": "set", "part": "body", "values": ["z": "0 m"]], ["op": "duplicate", "part": "ball"]])
        #expect(outcome.result["error"] == nil && outcome.result["edited"] == 2, "\(outcome.result)")
        let rows = list(outcome, "parts")
        #expect(rows.compactMap { $0["id"]?.string } == ["body", "ball_2"], "\(rows)")
        #expect(list(outcome, "problems").contains { $0["code"] == "belowFloor" && names($0["parts"]) == ["body"] }, "\(outcome.result)")
        #expect(list(outcome, "ops").compactMap { $0["op"]?.string } == ["set", "duplicate"])
    }
}
