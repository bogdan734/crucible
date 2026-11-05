import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

@MainActor @Suite(.serialized) struct BuildToolTests {
    private func project(measuring: Bool = false) throws -> (ProjectStore, ToolBox) {
        let store = ProjectStore(registry: FlowKinds.registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .user)
        return (store, ToolBox(store: store, presets: [], library: nil, runner: nil, scene: measuring ? try SceneProbe() : nil))
    }

    private func call(_ tools: ToolBox, _ name: String, _ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID())
    }

    private func build(_ tools: ToolBox, _ parts: JSONValue, parent: String? = nil) async -> ToolOutcome {
        await call(tools, "build", parent.map { ["parts": parts, "parent": .string($0)] } ?? ["parts": parts])
    }

    private func number(_ store: ProjectStore, _ id: ComponentID, _ key: ParamKey) -> Double? {
        guard case .number(let value)? = store.graph.value(of: id, key: key, registry: store.registry) else { return nil }
        return value
    }

    private func close(_ value: Double?, _ expected: Double) -> Bool { abs((value ?? .nan) - expected) < 1e-9 }

    private func ids(_ outcome: ToolOutcome) -> [String] {
        guard case .array(let rows)? = outcome.result["parts"] else { return [] }
        return rows.compactMap { $0["id"]?.string }
    }

    private static let table: JSONValue = [
        [
            "id": "top", "kind": "box", "name": "Столешница",
            "values": ["sizeX": "1.2 m", "sizeY": "70 cm", "sizeZ": 0.04, "z": "0.74 m"],
            "children": [
                ["id": "leg_a", "kind": "cylinder", "name": "Ножка", "values": ["radius": "3 cm", "length": "0.72 m", "x": 0.55, "y": 0.3, "z": -0.38]],
                ["id": "leg_b", "kind": "cylinder", "name": "Ножка", "values": ["radius": "3 cm", "length": "0.72 m", "x": -0.55, "y": 0.3, "z": -0.38]],
                ["kind": "cylinder", "name": "Отверстие", "values": ["radius": "1 cm", "length": "0.2 m", "mode": "cut"]],
            ],
        ]
    ]

    @Test func buildsATreeWithOneUndo() async throws {
        let (store, tools) = try project()
        let before = store.graph
        let outcome = await build(tools, Self.table)
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(ids(outcome) == ["top", "leg_a", "leg_b", "cylinder1"])
        #expect(store.graph.components["top"]?.parent == "tunnel" && store.graph.components["leg_a"]?.parent == "top")
        #expect(close(number(store, "top", "sizeY"), 0.7) && close(number(store, "top", "sizeZ"), 0.04) && close(number(store, "top", "z"), 0.74))
        #expect(store.graph.components["cylinder1"]?.name == "Отверстие")
        #expect(store.graph.value(of: "cylinder1", key: "mode", registry: store.registry) == .choice("cut"))
        // One call, one edit, one undo.
        #expect(outcome.edits.count == 1 && outcome.edits[0].note?.contains("4") == true, "\(outcome.edits)")
        _ = await call(tools, "undo", [:])
        #expect(store.graph == before)
    }

    @Test func aBadValueChangesNothing() async throws {
        let (store, tools) = try project()
        let before = store.graph
        func failure(_ parts: JSONValue) async -> String {
            let outcome = await build(tools, parts)
            #expect(store.graph == before && outcome.edits.isEmpty)
            return outcome.result["error"]?.string ?? ""
        }
        let words = await failure([["kind": "box"], ["kind": "box", "values": ["sizeX": "wide"]]])
        #expect(words.contains("parts[1].values.sizeX") && words.contains("not a number"), "\(words)")
        let range = await failure([["kind": "cylinder", "values": ["radius": "-1 m"]]])
        #expect(range.contains("parts[0].values.radius") && range.contains("within"), "\(range)")
        let key = await failure([["kind": "box", "children": [["kind": "box", "values": ["colour": "red"]]]]])
        #expect(key.contains("parts[0].children[0].values.colour") && key.contains("sizeZ"), "\(key)")
        let kind = await failure([["kind": "box"], ["kind": "box"], ["kind": "sofa"]])
        #expect(kind.contains("parts[2].kind") && kind.contains("sofa"), "\(kind)")
        let notAShape = await failure([["kind": "wind_tunnel"]])
        #expect(notAShape.contains("parts[0].kind") && notAShape.contains("not a shape"), "\(notAShape)")
        #expect(await failure([]).contains("parts"))
        #expect(await failure("a box").contains("parts"))
    }

    @Test func idsAreUniqueAndSlugs() async throws {
        let (store, tools) = try project()
        try store.apply(.add(Component(id: "wheel", kind: "sphere", name: "Колесо", parent: "tunnel")), origin: .user)
        let outcome = await build(tools, [
            ["id": "Колесо", "kind": "sphere"],
            ["id": "wheel", "kind": "sphere"],
            ["id": "wheel", "kind": "sphere"],
            ["id": "Rear Axle #2", "kind": "cylinder"],
            ["kind": "box"], ["kind": "box"],
        ])
        #expect(ids(outcome) == ["koleso", "wheel_2", "wheel_3", "rear_axle_2", "box1", "box2"], "\(outcome.result)")
        #expect(store.graph.components["wheel"]?.name == "Колесо" && store.graph.components.count == 8)
        // An id has to work as a name in a formula.
        #expect(ids(outcome).allSatisfy(Formula.isName))
    }

    @Test func formulasSeeNewSiblings() async throws {
        let (store, tools) = try project()
        let outcome = await build(tools, [
            [
                "id": "plate", "kind": "box", "values": ["sizeX": "2 m"],
                "parameters": [["name": "ratio", "unit": "1", "value": "0.25"]],
                "formulas": ["sizeY": "sizeX * ratio", "sizeZ": "rib.sizeZ / 2"],
            ],
            ["id": "rib", "kind": "box", "values": ["sizeZ": "0.2 m"], "formulas": ["sizeX": "plate.sizeX / 4"]],
        ])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(close(number(store, "plate", "sizeY"), 0.5) && close(number(store, "plate", "sizeZ"), 0.1) && close(number(store, "rib", "sizeX"), 0.5))
        _ = await call(tools, "set_parameter", ["component": "plate", "key": "sizeX", "value": "4 m"])
        #expect(close(number(store, "plate", "sizeY"), 1.0) && close(number(store, "rib", "sizeX"), 1.0))
        // A formula that cannot be read names where it is.
        let bad = await build(tools, [["kind": "box", "formulas": ["sizeY": "sizeX *"]]])
        #expect(bad.result["error"]?.string?.contains("parts[0].formulas.sizeY") == true, "\(bad.result)")
    }

    @Test func sketchesComeAsPoints() async throws {
        let (store, tools) = try project()
        let outcome = await build(tools, [
            ["id": "angle", "kind": "extrude", "profile": ["points": [[0, 0], [100, 0], [100, 20], [20, 20], [20, 100], [0, 100]], "unit": "mm"], "values": ["depth": "30 mm"]],
        ])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        guard case .points(let points)? = store.graph.value(of: "angle", key: "profile", registry: store.registry) else {
            Issue.record("no sketch")
            return
        }
        #expect(points.count == 6 && abs(points[1].x - 0.1) < 1e-12 && abs(points[4].y - 0.1) < 1e-12)
        let few = await build(tools, [["kind": "extrude", "profile": ["points": [[0, 0], [1, 1]]]]])
        #expect(few.result["error"]?.string?.contains("parts[0].profile") == true, "\(few.result)")
    }

    @Test func aSketchCanBeANamedShape() async throws {
        let (store, tools) = try project()
        let outcome = await build(tools, [
            ["id": "pipe", "kind": "revolve", "profile": ["shape": "circle", "at": [0.12, 0], "diameter": "60 mm"], "values": ["angle": 90]],
            ["id": "nut", "kind": "extrude", "profile": ["shape": "polygon", "sides": 6, "across": "17 mm"], "values": ["depth": "6 mm"]],
        ])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        guard case .points(let circle)? = store.graph.value(of: "pipe", key: "profile", registry: store.registry),
            case .points(let hexagon)? = store.graph.value(of: "nut", key: "profile", registry: store.registry)
        else {
            Issue.record("no sketch")
            return
        }
        #expect(circle.count == 48 && abs(circle.map(\.x).min()! - 0.09) < 1e-9 && abs(circle.map(\.x).max()! - 0.15) < 1e-9)
        #expect(abs(circle.map(\.y).max()! - 0.03) < 1e-3)
        // Across flats is the distance between two parallel sides: with a corner on +x the flats face up and down.
        #expect(hexagon.count == 6 && abs(hexagon.map(\.y).max()! - hexagon.map(\.y).min()! - 0.017) < 1e-9)
        #expect(abs(hexagon.map(\.x).max()! - 0.017 / 3.0.squareRoot()) < 1e-9)
    }

    @Test func aNamedShapeNeedsItsSizeOnce() async throws {
        let (store, tools) = try project()
        let before = store.graph
        for (shape, text) in [
            (["shape": "circle"], "diameter"),
            (["shape": "circle", "radius": "1 cm", "diameter": "2 cm"], "only one"),
            (["shape": "polygon", "across": "1 cm"], "sides"),
            (["shape": "polygon", "sides": 2, "across": "1 cm"], "sides"),
            (["shape": "polygon", "sides": 6], "across"),
            (["shape": "star", "radius": "1 cm"], "circle"),
        ] as [([String: JSONValue], String)] {
            let outcome = await build(tools, [["kind": "extrude", "profile": .object(shape)]])
            let message = outcome.result["error"]?.string ?? ""
            #expect(message.contains("parts[0].profile") && message.contains(text), "\(shape): \(message)")
        }
        #expect(store.graph == before)
    }

    @Test func parametersAreFoundByTheirNames() async throws {
        let (store, tools) = try project()
        let outcome = await build(tools, [["id": "slab", "kind": "box", "values": ["height": "30 cm", "Length": "2 m", "width": "1 m"]]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(close(number(store, "slab", "sizeZ"), 0.3) && close(number(store, "slab", "sizeX"), 2) && close(number(store, "slab", "sizeY"), 1))
        // A prism is as high as the outline is pushed.
        let prism = await build(tools, [["id": "prism", "kind": "extrude", "values": ["height": "7 mm"]]])
        #expect(prism.result["error"] == nil && close(number(store, "prism", "depth"), 0.007), "\(prism.result)")
    }

    @Test func aMemberThatIsNoPartMemberIsRefused() async throws {
        let (store, tools) = try project()
        let before = store.graph
        let invented = await build(tools, [["kind": "box", "position": [0, 0, 1]]])
        #expect(invented.result["error"]?.string?.contains("parts[0].position") == true && invented.result["error"]?.string?.contains("children") == true)
        #expect(store.graph == before)
    }

    @Test func aParameterOutsideValuesIsTakenAsAValue() async throws {
        let (store, tools) = try project()
        let outcome = await build(tools, [["id": "rod", "kind": "cylinder", "radius": "3 cm", "length": "0.2 m", "mode": "add"]])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(close(number(store, "rod", "radius"), 0.03) && close(number(store, "rod", "length"), 0.2))
        let before = store.graph
        let twice = await build(tools, [["kind": "cylinder", "radius": "3 cm", "values": ["radius": "4 cm"]]])
        #expect(twice.result["error"]?.string?.contains("parts[0].radius") == true && twice.result["error"]?.string?.contains("twice") == true)
        #expect(store.graph == before)
    }

    @Test func aDiameterIsTwiceARadius() async throws {
        let (store, tools) = try project()
        let outcome = await build(tools, [
            ["id": "rod", "kind": "cylinder", "values": ["diameter": "10 cm", "length": "8 cm"]],
            ["id": "taper", "kind": "cone", "values": ["diameter1": "6 cm", "diameter2": "2 cm", "length": "5 cm"]],
            ["id": "ring", "kind": "torus", "values": ["majorDiameter": "60 cm", "minorDiameter": "6 cm"]],
            ["id": "ball", "kind": "sphere", "diameter": "30 cm"],
        ])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        #expect(close(number(store, "rod", "radius"), 0.05) && close(number(store, "rod", "length"), 0.08))
        #expect(close(number(store, "taper", "radius1"), 0.03) && close(number(store, "taper", "radius2"), 0.01))
        #expect(close(number(store, "ring", "majorRadius"), 0.3) && close(number(store, "ring", "minorRadius"), 0.03))
        #expect(close(number(store, "ball", "radius"), 0.15))
        let before = store.graph
        let both = await build(tools, [["kind": "cylinder", "values": ["radius": "3 cm", "diameter": "6 cm"]]])
        #expect(both.result["error"]?.string?.contains("parts[0].values.") == true && both.result["error"]?.string?.contains("twice") == true)
        #expect(store.graph == before)
    }

    @Test func partsGoInsideAShapeWhenAskedAndStartAtItsOrigin() async throws {
        let (store, tools) = try project()
        _ = await build(tools, [["id": "base", "kind": "box"]])
        let outcome = await build(tools, [["id": "pin", "kind": "cylinder"]], parent: "base")
        #expect(outcome.result["error"] == nil)
        #expect(store.graph.components["pin"]?.parent == "base" && number(store, "pin", "z") == 0)
        // A body at the top of the model starts above the road, as a new shape from the window does.
        #expect(number(store, "base", "z") == 0.75)
    }

    @Test func theAnswerSaysWhereThePartsAreAndWhatIsWrong() async throws {
        let (_, tools) = try project(measuring: true)
        let outcome = await build(tools, [
            ["id": "sunk", "kind": "box", "values": ["z": 0, "sizeX": 1, "sizeY": 1, "sizeZ": 1]],
            ["id": "ball", "kind": "sphere", "values": ["x": 3, "z": "0.5 m", "radius": "0.5 m"]],
        ])
        guard case .array(let rows)? = outcome.result["parts"], rows.count == 2 else {
            Issue.record("rows: \(outcome.result)")
            return
        }
        #expect(rows[0]["path"] == "parts[0]" && rows[1]["path"] == "parts[1]")
        guard case .array(let low)? = rows[0]["min"], case .array(let high)? = rows[1]["max"] else {
            Issue.record("no boxes: \(rows)")
            return
        }
        #expect(abs((low[2].number ?? 0) + 0.5) < 1e-3 && abs((high[0].number ?? 0) - 3.5) < 1e-3)
        guard case .array(let problems)? = outcome.result["problems"] else {
            Issue.record("no problems list")
            return
        }
        #expect(problems.contains { $0["code"] == "belowFloor" })
    }

    @Test func aPartCanAskToBePlacedWithoutArithmeticOnZ() async throws {
        let (store, tools) = try project(measuring: true)
        let outcome = await build(tools, [
            [
                "id": "table", "kind": "box", "values": ["sizeX": 1.2, "sizeY": 0.7, "sizeZ": 0.04], "place": ["on": "floor"],
                "children": [["id": "leg", "kind": "cylinder", "values": ["radius": 0.03, "length": 0.72, "x": 0.5, "y": 0.3, "z": -0.38]]],
            ],
            ["id": "cup", "kind": "cylinder", "values": ["radius": 0.04, "length": 0.1], "place": ["on": "table", "center": true]],
        ])
        #expect(outcome.result["error"] == nil, "\(outcome.result)")
        let extents = try SceneProbe().extents(store.graph, registry: store.registry)
        let (leg, table, cup) = (try #require(extents["leg"]).bounds, try #require(extents["table"]).bounds, try #require(extents["cup"]).bounds)
        // The table reaches as far as its leg: the leg stands on the floor, and the plate top is 0.74 + 0.02 above it.
        #expect(abs(leg.min.z) < 1e-3 && abs(cup.min.z - table.max.z) < 1e-3 && abs(table.max.z - 0.76) < 1e-3, "\(leg) \(table) \(cup)")
        #expect(abs(cup.center.x - table.center.x) < 1e-3 && abs(cup.center.y - table.center.y) < 1e-3)
        // One call, one edit.
        #expect(outcome.edits.count == 1 && outcome.edits[0].note?.contains("3") == true, "\(outcome.edits)")
    }

    @Test func aPlacementThatCannotBeDoneNamesItsPlace() async throws {
        let (store, tools) = try project(measuring: true)
        let before = store.graph
        let side = await build(tools, [["kind": "box"], ["kind": "box", "place": ["against": "box1", "side": "sideways"]]])
        #expect(side.result["error"]?.string?.contains("parts[1].place.side") == true, "\(side.result)")
        let shape = await build(tools, [["kind": "box", "place": "floor"]])
        #expect(shape.result["error"]?.string?.contains("parts[0].place") == true, "\(shape.result)")
        let (_, blind) = try project(measuring: false)
        let unmeasured = await build(blind, [["kind": "box", "place": ["on": "floor"]]])
        #expect(unmeasured.result["error"]?.string?.contains("parts[0].place") == true && unmeasured.result["error"]?.string?.contains("not available") == true, "\(unmeasured.result)")
        #expect(store.graph == before)
    }
}
