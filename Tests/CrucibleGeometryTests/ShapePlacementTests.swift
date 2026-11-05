import CrucibleCore
import Testing

@testable import CrucibleGeometry

@Suite struct ShapePlacementTests {
    /// A tunnel with one sphere in it.
    private func graph() throws -> ModelGraph {
        var registry = ShapeKinds.registry
        try registry.register(ComponentSpec(kind: "wind_tunnel", names: [.en: "Tunnel"]))
        var graph = ModelGraph()
        graph = try graph.applying(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "T")), registry: registry).graph
        let body = Component(id: "body1", kind: "sphere", name: "S", parent: "tunnel")
        return try graph.applying(.add(body), registry: registry).graph
    }

    @Test func addsIntoTheSelectedShapeOrTheTunnel() throws {
        let graph = try graph()
        let (inside, insideID) = ShapePlacement.addition(kind: "cylinder", into: "body1", graph: graph)
        guard case .add(let hole) = inside else { throw CancellationError() }
        #expect(insideID == "cylinder1" && hole.parent == "body1" && hole.values["z"] == nil)
        let (top, _) = ShapePlacement.addition(kind: "box", into: nil, graph: graph)
        guard case .add(let block) = top else { throw CancellationError() }
        #expect(block.parent == "tunnel" && block.values["z"] == .number(0.75) && block.name == "Брусок 1")
    }

    @Test func meshKeepsItsFileAndUnit() throws {
        let (command, _) = ShapePlacement.meshAddition(hash: "abc", fileName: "car.stl", into: nil, graph: try graph())
        guard case .add(let mesh) = command else { throw CancellationError() }
        #expect(mesh.kind == "mesh" && mesh.name == "car.stl" && mesh.values["asset"] == .text("abc"))
        #expect(mesh.values["unit"] == .choice("mm"))
    }
}
