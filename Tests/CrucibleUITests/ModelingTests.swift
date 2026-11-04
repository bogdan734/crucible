import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Testing
import simd

@testable import CrucibleUI

@MainActor @Suite struct ProfileEditorModelTests {
    let square: [SIMD2<Double>] = [[-1, 0], [1, 0], [1, 1], [-1, 1]]

    @Test func dragCommitsOneCommand() throws {
        var editor = ProfileEditorModel(outline: square, smooth: false)
        editor.move(1, to: [2, 0])
        editor.smooth = true
        let store = ProjectStore(registry: FlowKinds.registry, graph: FlowKinds.starterGraph())
        try store.apply(.add(Component(id: "plate", kind: "extrude", name: "P", parent: "tunnel")), origin: .user)
        let before = store.journal.count
        try store.apply(editor.command(for: "plate", key: "profile"), origin: .user)
        #expect(store.journal.count == before + 1)
        #expect(store.graph.value(of: "plate", key: "profile", registry: store.registry) == .points([[-1, 0], [2, 0], [1, 1], [-1, 1]]))
        #expect(store.graph.value(of: "plate", key: "smooth", registry: store.registry) == .flag(true))
        #expect(store.undo())
        #expect(store.graph.value(of: "plate", key: "smooth", registry: store.registry) == .flag(false))
    }

    @Test func insertBetween() {
        var editor = ProfileEditorModel(outline: square, smooth: false)
        let edge = editor.nearestEdge(to: [0, -0.1])
        #expect(edge?.index == 0)
        let index = editor.insert(after: 0, at: [0, 0])
        #expect(index == 1 && editor.outline == [[-1, 0], [0, 0], [1, 0], [1, 1], [-1, 1]])
        editor.delete(1)
        editor.delete(0)
        editor.delete(0)
        #expect(editor.outline.count == 3, "never fewer than three points")
    }

    @Test func symmetricMirrorsPoints() {
        var editor = ProfileEditorModel(outline: square, smooth: false)
        editor.setSymmetric(true)
        #expect(editor.points == [[0, 0], [1, 0], [1, 1], [0, 1]])
        #expect(editor.outline == [[0, 0], [1, 0], [1, 1], [0, 1], [-1, 1], [-1, 0]])
        editor.move(1, to: [2, 0])
        editor.move(0, to: [0.5, -0.2])
        #expect(editor.outline == [[0, -0.2], [2, 0], [1, 1], [0, 1], [-1, 1], [-2, 0]])
        editor.setSymmetric(false)
        #expect(editor.points.count == 6)
    }
}

@MainActor @Suite struct MoveGizmoTests {
    private let camera = OrbitCamera(target: [0, 0, 0.75], distance: 6, yaw: -0.6, pitch: 0.3)
    private let aspect: Float = 1.5

    private func gizmo(_ store: ProjectStore) throws -> MoveGizmo {
        try #require(MoveGizmo(node: "body1", graph: store.graph, registry: store.registry))
    }

    @Test func dragAlongXChangesOnlyX() throws {
        let store = ProjectStore(registry: FlowKinds.registry, graph: FlowKinds.starterGraph())
        let gizmo = try gizmo(store)
        let arrows = try #require(gizmo.screenArrows(camera, aspect: aspect))
        let tip = arrows[0].tip
        let grab = SIMD2(tip.x / aspect, tip.y) * 0.8 + SIMD2(arrows[0].start.x / aspect, arrows[0].start.y) * 0.2
        #expect(gizmo.handle(at: grab, camera: camera, aspect: aspect) == 0)
        let along = SIMD2((tip.x - arrows[0].start.x) / aspect, tip.y - arrows[0].start.y)
        let command = try #require(gizmo.command(axis: 0, from: grab, to: grab + along, camera: camera, aspect: aspect))
        guard case let .set(id, key, .number(x)) = command else {
            Issue.record("expected a set, got \(command)")
            return
        }
        #expect(id == "body1" && key == "x")
        #expect(abs(x - Double(MoveGizmo.length(camera))) < 1e-3, "one arrow length along x: \(x)")
    }

    @Test func gestureUndoesInOneStep() throws {
        let store = ProjectStore(registry: FlowKinds.registry, graph: FlowKinds.starterGraph())
        let before = store.graph
        let gizmo = try gizmo(store)
        let command = try #require(gizmo.command(axis: 2, from: [0, 0], to: [0, 0.3], camera: camera, aspect: aspect))
        try store.apply(command, origin: .user)
        #expect(store.graph != before)
        #expect(store.undo())
        #expect(store.graph == before)
    }

    @Test func nestedNodeMovesInItsParentsFrame() throws {
        var graph = FlowKinds.starterGraph()
        let child = Component(id: "bump", kind: "sphere", name: "B", parent: "body1", values: ["x": .number(0.4)])
        graph = try graph.applying(.add(child), registry: FlowKinds.registry).graph
        graph = try graph.applying(.set("body1", "scale", .number(2)), registry: FlowKinds.registry).graph
        let gizmo = try #require(MoveGizmo(node: "bump", graph: graph, registry: FlowKinds.registry))
        #expect(simd_distance(gizmo.origin, [0.8, 0, 0.75]) < 1e-6)
        #expect(gizmo.unitsPerMetre == 0.5)
    }
}

@Suite struct ShapeCatalogTests {
    @Test func addsIntoTheSelectedShapeOrTheTunnel() throws {
        let graph = FlowKinds.starterGraph()
        let (inside, insideID) = ShapeCatalog.addition(kind: "cylinder", selection: "body1", graph: graph)
        guard case .add(let hole) = inside else { throw CancellationError() }
        #expect(insideID == "cylinder1" && hole.parent == "body1" && hole.values["z"] == nil)
        let (top, _) = ShapeCatalog.addition(kind: "box", selection: nil, graph: graph)
        guard case .add(let block) = top else { throw CancellationError() }
        #expect(block.parent == "tunnel" && block.values["z"] == .number(0.75) && block.name == "Брусок 1")
    }
}
