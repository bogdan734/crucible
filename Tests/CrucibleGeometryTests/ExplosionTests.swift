import CrucibleCore
import Testing
import simd

@testable import CrucibleGeometry

@Suite struct ExplosionTests {
    private let registry = ShapeKinds.registry

    /// A group at (1, 2, 0), turned `turn` radians about z, holding three blocks of 0.1 m a side at x = 0, 0.2 and 0.6 of its own
    /// frame, and a hole cut through the middle one.
    private func unit(turn: Double = 0) throws -> ModelGraph {
        var graph = ModelGraph()
        func add(_ id: ComponentID, _ kind: String, parent: ComponentID? = nil, _ values: [ParamKey: ParamValue] = [:]) throws {
            graph = try graph.applying(.add(Component(id: id, kind: kind, name: id.raw, parent: parent, values: values)), registry: registry).graph
        }
        let size: [ParamKey: ParamValue] = ["sizeX": .number(0.1), "sizeY": .number(0.1), "sizeZ": .number(0.1)]
        try add("unit", "group", ["x": .number(1), "y": .number(2), "rz": .number(turn)])
        for (id, x) in [("a", 0.0), ("b", 0.2), ("c", 0.6)] {
            try add(ComponentID(id), "box", parent: "unit", size.merging(["x": .number(x)]) { $1 })
        }
        try add("hole", "cylinder", parent: "b", ["mode": .choice("cut"), "radius": .number(0.02), "length": .number(0.3)])
        return graph
    }

    /// The box round each node as the compiler draws it, world metres.
    private func boxes(_ graph: ModelGraph) throws -> [ComponentID: AABB] {
        let program = try ShapeCompiler.compile(graph, bodies: ShapeCompiler.roots(in: graph), registry: registry)
        return Dictionary(uniqueKeysWithValues: zip(program.nodes, program.nodeBounds))
    }

    private func number(_ graph: ModelGraph, _ id: ComponentID, _ key: ParamKey) -> Double {
        guard case .number(let value)? = graph.value(of: id, key: key, registry: registry) else { return .nan }
        return value
    }

    @Test func thePartsOfAGroupAreWhatIsAddedToItAndThereAreTwoOrMoreOfThem() throws {
        let graph = try unit()
        #expect(Explosion.parts(of: "unit", in: graph, registry: registry) == ["a", "b", "c"], "the hole is cut from b and does not travel")
        #expect(Explosion.parts(of: "b", in: graph, registry: registry).isEmpty, "a block is not a group")
        #expect(Explosion.parts(of: "nothing", in: graph, registry: registry).isEmpty)
        let lone = try graph.applying(.batch([.remove("hole"), .remove("b"), .remove("c")]), registry: registry).graph
        #expect(Explosion.parts(of: "unit", in: lone, registry: registry).isEmpty, "one part has nothing to pull apart from")
    }

    @Test func offsetsGrowWithTheDistanceOfEachCentreFromTheMiddle() {
        func box(_ low: Double, _ high: Double) -> AABB { AABB(min: [low, 0, 0], max: [high, 0.02, 0.01]) }
        // Centres at x = 20, 40 and 120 mm in boxes spanning 0 to 140 mm: the middle is at 70.
        let boxes: [ComponentID: AABB] = ["block": box(0, 0.04), "pin2": box(0.02, 0.06), "pin": box(0.10, 0.14)]
        let half = Explosion.offsets(boxes: boxes, axis: .x, factor: 0.5)
        let wanted: [ComponentID: SIMD3<Double>] = ["block": [-0.025, 0, 0], "pin2": [-0.015, 0, 0], "pin": [0.025, 0, 0]]
        #expect(Set(half.keys) == Set(wanted.keys))
        for (id, offset) in wanted { #expect(simd_length(half[id]! - offset) < 1e-12, "\(id.raw): \(half[id]!)") }
        #expect(Explosion.offsets(boxes: boxes, axis: .x, factor: 0).values.allSatisfy { $0 == .zero }, "factor 0 is the group as it stands")
        #expect(Explosion.offsets(boxes: boxes, axis: .z, factor: 2).values.allSatisfy { $0 == .zero }, "nothing lies apart along z")
        #expect(Explosion.offsets(boxes: [:], axis: .x, factor: 1).isEmpty)
    }

    @Test func partsMoveApartAlongTheAxisOfTheGroupAndTheCutStaysWhereItWas() throws {
        let graph = try unit()
        let moved = try Explosion(group: "unit", axis: .x, factor: 0.5).moved(graph, registry: registry)
        // Centres at 1.0, 1.2 and 1.6 in the world, the boxes span 0.95 to 1.65, the middle is 1.3.
        for (id, x) in [("a", -0.15), ("b", 0.15), ("c", 0.75)] {
            #expect(abs(number(moved, ComponentID(id), "x") - x) < 1e-9, "\(id): \(number(moved, ComponentID(id), "x"))")
        }
        #expect(number(moved, "hole", "x") == number(graph, "hole", "x") && number(moved, "unit", "x") == 1, "the cut and the group stay")
        #expect(number(moved, "a", "y") == number(graph, "a", "y") && number(moved, "a", "z") == number(graph, "a", "z"), "only along the axis")
        #expect(number(graph, "a", "x") == 0, "the model it came from is not touched")
    }

    @Test func partsMoveApartAlongTheWorldAxisEvenInATurnedGroup() throws {
        let graph = try unit(turn: .pi / 2)  // the group's x now runs along the world's y
        let before = try boxes(graph)
        let moved = try Explosion(group: "unit", axis: .y, factor: 0.5).moved(graph, registry: registry)
        let after = try boxes(moved)
        // Centres at y = 2.0, 2.2 and 2.6, the boxes span 1.95 to 2.65, the middle is 2.3.
        for (id, y) in [("a", 1.85), ("b", 2.15), ("c", 2.75)] {
            #expect(abs(after[ComponentID(id)]!.center.y - y) < 1e-9, "\(id): \(after[ComponentID(id)]!.center)")
            #expect(abs(after[ComponentID(id)]!.center.x - before[ComponentID(id)]!.center.x) < 1e-9, "\(id) does not slide sideways")
        }
        let across = try Explosion(group: "unit", axis: .x, factor: 1).moved(graph, registry: registry)
        for (id, box) in try boxes(across) {
            #expect(simd_length(box.center - before[id]!.center) < 1e-9, "\(id.raw): along x the turned blocks all stand at the same place")
        }
    }

    @Test func aFormulaOnAMovedPartIsReplacedByItsNumberAndNothingElseLosesOne() throws {
        let graph = try unit().applying(
            .batch([.setFormula("b", "x", Formula("100 mm + 100 mm")), .setFormula("b", "z", Formula("50 mm + 50 mm"))]), registry: registry
        ).graph
        let moved = try Explosion(group: "unit", axis: .x, factor: 0.5).moved(graph, registry: registry)
        #expect(abs(number(moved, "b", "x") - 0.15) < 1e-9, "from the formula's 0.2")
        #expect(moved.components["b"]?.formulas["x"] == nil, "the formula that decided x does not hold it where it was")
        #expect(moved.components["b"]?.formulas["z"] != nil, "z did not move, so its formula stays")
    }

    @Test func nothingMovesAtFactorZeroForALonePartOrForNoGroup() throws {
        let graph = try unit()
        #expect(try Explosion(group: "unit", factor: 0).moved(graph, registry: registry) == graph)
        #expect(try Explosion(group: "b", factor: 1).moved(graph, registry: registry) == graph)
        #expect(try Explosion(group: "nothing", factor: 1).moved(graph, registry: registry) == graph)
        let lone = try graph.applying(.batch([.remove("hole"), .remove("b"), .remove("c")]), registry: registry).graph
        #expect(try Explosion(group: "unit", factor: 1).moved(lone, registry: registry) == lone)
    }
}
