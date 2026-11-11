import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import Foundation
import Testing

@testable import CrucibleCAD
@testable import CrucibleGeometry

private let engineIsThere = CADEngine.isAvailable()

/// The steps of the test plate.
private enum Plate {
    static let recipe = CADPartRecipe(features: [.pad("plate", sketch: .rectangle(width: "w", height: "h"), distance: "t")])

    static let bore = CADFeature.pocket(
        "bored",
        sketch: CADSketch(
            elements: [.circle(center: [200, 100], radius: 40)],
            constraints: [.init(.radius, .init(0), value: 40), .init(.distanceX, .init(0, 3), value: 200), .init(.distanceY, .init(0, 3), value: 100)]),
        distance: "t", base: "plate")
}

/// A plate 400 × 200 × 100 mm in a wind tunnel; its sizes are the part's own parameters.
@MainActor private struct Bench {
    let store = ProjectStore(registry: FlowKinds.registry)
    let builder = CADPartBuilder()

    /// The tunnel and the plate in it.
    func setUp() async throws {
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Tunnel")), origin: .cli)
        let part = try CADPart.new(
            "plate", name: "Plate", parent: "tunnel",
            parameters: [CADPart.length("w", mm: 400), CADPart.length("h", mm: 200), CADPart.length("t", mm: 100)], recipe: Plate.recipe,
            values: ["z": .number(0.5)])
        try await builder.apply(part, to: "plate", in: store, origin: .cli)
    }

    func key() throws -> String {
        try #require(ShapeKinds.cadPartKey(of: "plate", in: store.graph, registry: store.registry))
    }
}

@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) @MainActor struct CADPartTests {
    @Test func editingADimensionRebuildsTheSolid() async throws {
        let bench = Bench()
        try await bench.setUp()
        let before = try bench.key()
        let second = try await bench.builder.apply(.set("plate", "w", .number(0.5)), to: "plate", in: bench.store, origin: .user)
        #expect(abs(second.volume - 500 * 200 * 100 / 1e9) < 1e-12)
        #expect(try bench.key() != before)
        #expect(MeshStore.shared.report(try bench.key()) != nil)
        await bench.builder.stop()
    }

    @Test func undoRestoresTheRecipe() async throws {
        let bench = Bench()
        try await bench.setUp()
        let graph = bench.store.graph, key = try bench.key()
        let bored = try CADPart.command(.addFeature(Plate.bore), on: "plate", in: graph)
        let result = try await bench.builder.apply(bored, to: "plate", in: bench.store, origin: .user)
        #expect(abs(result.volume - (400 * 200 * 100 - Double.pi * 40 * 40 * 100) / 1e9) < 1e-12)
        #expect(try bench.key() != key)
        bench.store.undo()
        #expect(bench.store.graph == graph)
        #expect(try CADPart.recipe(of: try #require(bench.store.graph.components["plate"])) == Plate.recipe)
        #expect(try bench.key() == key && MeshStore.shared.report(key) != nil, "the old mesh is still there")
        await bench.builder.stop()
    }

    @Test func aFailedBuildLeavesTheModelAlone() async throws {
        let bench = Bench()
        try await bench.setUp()
        let graph = bench.store.graph
        // Two radii for one circle: the sketch cannot be solved, and only FreeCAD finds that out.
        let contradiction = CADSketch(
            elements: [.circle(center: [200, 100], radius: 40)], constraints: [.init(.radius, .init(0), value: 40), .init(.radius, .init(0), value: 30)])
        let broken = try CADPart.command(.addFeature(.pocket("bad", sketch: contradiction, distance: "t", base: "plate")), on: "plate", in: graph)
        do {
            try await bench.builder.apply(broken, to: "plate", in: bench.store, origin: .user)
            Issue.record("the broken step was accepted")
        } catch let CADError.feature(index, name, _) {
            #expect(index == 1 && name == "bad")
        }
        #expect(bench.store.graph == graph)
        await bench.builder.stop()
    }

    /// What happens when a project is opened, or a change is undone to numbers this session never built: the mesh is not
    /// in the store, so it is built; a part with no steps yet is left alone.
    @Test func partsWithoutAMeshAreBuiltOnDemand() async throws {
        let bench = Bench()
        try await bench.setUp()
        try bench.store.apply(CADPart.new("empty", name: "Empty", parent: "tunnel", parameters: [], recipe: CADPartRecipe()), origin: .user)
        try bench.store.apply(.set("plate", "w", .number(0.45)), origin: .user)
        let key = try bench.key()
        #expect(MeshStore.shared.report(key) == nil)

        try await bench.builder.buildMissing(in: bench.store)
        #expect(MeshStore.shared.report(key) != nil)
        #expect(MeshStore.shared.volume(key, scale: 0.001, cells: 64) != nil)
        await bench.builder.stop()
    }

    @Test func aCadPartVoxelisesWithinOnePercentOfItsVolume() async throws {
        let bench = Bench()
        try await bench.setUp()
        let bored = try CADPart.command(.addFeature(Plate.bore), on: "plate", in: bench.store.graph)
        let solid = try await bench.builder.apply(bored, to: "plate", in: bench.store, origin: .user)
        let found = try SceneProbe().volume(in: bench.store.graph, registry: bench.store.registry)
        #expect(abs(found - solid.volume) <= 0.01 * solid.volume, "\(found) against \(solid.volume)")
        await bench.builder.stop()
    }

    @Test func aCadPartRunsInTheTunnel() async throws {
        let bench = Bench()
        try await bench.setUp()
        let simulation = TunnelSimulation(context: try GPUContext(), cells: [.look: 200_000])
        let result = try await simulation.outcome(bench.store.graph, target: "tunnel", fidelity: .look) { _ in }.result
        let drag = try #require(result.metrics["drag:plate"]?.value)
        #expect(drag.isFinite && drag > 0, "drag \(drag)")
        #expect((result.metrics["frontalArea:plate"]?.value ?? 0) > 0)
        await bench.builder.stop()
    }
}

@Suite struct CADPartEditTests {
    @Test func aPartOfNothingButScrewsNutsAndWashersIsAFastener() {
        #expect(CADPartRecipe(features: [.bolt("b", thread: "M8", length: 30)]).isFastener)
        #expect(CADPartRecipe(features: [.nut("n", thread: "M8")]).isFastener)
        #expect(CADPartRecipe(features: [.washer("w", thread: "M8")]).isFastener)
        #expect(!CADPartRecipe(features: [.box("body", size: [10, 10, 10])]).isFastener)
        #expect(!CADPartRecipe(features: [.cylinder("pin", radius: 3, height: 30)]).isFastener, "a pin is a cylinder, which the recipe cannot tell from a shaft")
        #expect(!CADPartRecipe(features: [.box("body", size: [10, 10, 10]), .bolt("b", thread: "M8", length: 30)]).isFastener)
        #expect(!CADPartRecipe().isFastener, "no steps, no fastener")
    }

    private func edit(_ edits: [CADPartEdit], from start: CADPartRecipe = Plate.recipe) throws -> CADPartRecipe {
        try edits.reduce(start) { try CADPart.applying($1, to: $0) }
    }

    @Test func featuresAreAddedEditedMovedAndRemoved() throws {
        let hole = CADFeature.cut("hole", base: "plate", tool: "pin")
        let pin = CADFeature.cylinder("pin", radius: 4, height: 10)
        let added = try edit([.addFeature(pin, at: 0), .addFeature(hole)])
        #expect(added.features.map(\.id) == ["pin", "plate", "hole"])
        let moved = try edit([.reorderFeature("pin", to: 1)], from: added)
        #expect(moved.features.map(\.id) == ["plate", "pin", "hole"])
        var wider = pin
        wider.radius = 5
        #expect(try edit([.editFeature(wider)], from: added).features[0].radius == 5)
        #expect(try edit([.removeFeature("hole")], from: added).features.map(\.id) == ["pin", "plate"])
    }

    @Test func appendedStepsComeLastAndANamedResultFollowsThem() throws {
        let pin = CADFeature.cylinder("pin", radius: 4, height: 10)
        let joined = CADFeature.union("joined", base: "plate", tool: "pin")
        let appended = try edit([.append([pin, joined])])
        #expect(appended.features.map(\.id) == ["plate", "pin", "joined"] && appended.result == nil, "the last step is the result already")
        var named = Plate.recipe
        named.result = "plate"
        #expect(try edit([.append([pin, joined])], from: named).result == "joined", "a result that was named moves to the last step added")
        #expect(try edit([.append([])]) == Plate.recipe)
        // All or nothing: a step that is wrong leaves the steps before it out as well.
        #expect(throws: CADPartError.duplicateFeature("plate")) { try edit([.append([pin, .box("plate", size: [1, 1, 1])])]) }
        #expect(throws: CADPartError.dangling("joined", uses: "pin")) { try edit([.append([joined, pin])]) }
    }

    @Test func anArrayBuildsOnTheSolidItRepeats() {
        let row = CADFeature.linearArray("row", base: "pin", count: 3, step: [10, 0, 0])
        #expect(CADPartRecipe(features: [row]).problem() == .dangling("row", uses: "pin"))
        #expect(CADPartRecipe(features: [.cylinder("pin", radius: 1, height: 5), row]).problem() == nil)
    }

    @Test func mistakesNameTheFeature() throws {
        let pin = CADFeature.cylinder("pin", radius: 4, height: 10)
        let withHole = try edit([.addFeature(pin), .addFeature(.cut("hole", base: "plate", tool: "pin"))])
        #expect(throws: CADPartError.duplicateFeature("pin")) { try edit([.addFeature(pin)], from: withHole) }
        #expect(throws: CADPartError.unknownFeature("nothing")) { try edit([.removeFeature("nothing")]) }
        #expect(throws: CADPartError.featureInUse("pin", by: "hole")) { try edit([.removeFeature("pin")], from: withHole) }
        #expect(throws: CADPartError.positionOutOfRange(9, count: 1)) { try edit([.addFeature(pin, at: 9)]) }
        #expect(throws: CADPartError.dangling("hole", uses: "pin")) { try edit([.addFeature(.cut("hole", base: "plate", tool: "pin"))]) }
        #expect(throws: CADPartError.dangling("hole", uses: "pin")) { try edit([.reorderFeature("pin", to: 2)], from: withHole) }
    }

    @Test func theRecipeIsTheSameTextEachTime() throws {
        let graph = try ModelGraph().applying(
            CADPart.new("p", name: "P", parent: nil, parameters: [CADPart.length("w", mm: 40)], recipe: Plate.recipe), registry: FlowKinds.registry
        ).graph
        let again = try ModelGraph().applying(
            CADPart.new("p", name: "P", parent: nil, parameters: [CADPart.length("w", mm: 40)], recipe: Plate.recipe), registry: FlowKinds.registry
        ).graph
        #expect(graph == again)
        #expect(ShapeKinds.cadNumbers(of: "p", in: graph, registry: FlowKinds.registry) == ["w": 40])
    }
}
