import CrucibleCore
import CrucibleFlow
import Testing
import simd

@testable import CrucibleUI

@Suite struct OrbitCameraTests {
    @Test func orbitKeepsDistance() {
        var camera = OrbitCamera.initial
        for step in 0..<50 { camera.orbit(deltaYaw: 0.37, deltaPitch: step.isMultiple(of: 2) ? 0.21 : -0.4) }
        #expect(abs(simd_distance(camera.position, camera.target) - camera.distance) < 1e-4)
    }

    @Test func pitchStopsBeforeThePoles() {
        var camera = OrbitCamera.initial
        camera.orbit(deltaYaw: 0, deltaPitch: 10)
        #expect(camera.pitch < .pi / 2 && camera.position.z > camera.target.z)
        camera.orbit(deltaYaw: 0, deltaPitch: -20)
        #expect(camera.pitch > -.pi / 2 && camera.position.z < camera.target.z)
    }

    @Test func viewMatrixPutsTheTargetOnTheAxis() {
        let camera = OrbitCamera.initial
        let seen = camera.viewMatrix() * SIMD4(camera.target, 1)
        #expect(abs(seen.x) < 1e-5 && abs(seen.y) < 1e-5)
        #expect(abs(seen.z + camera.distance) < 1e-4)
    }

    @Test func zoomIsClamped() {
        var camera = OrbitCamera.initial
        camera.zoom(factor: 1e-9)
        #expect(camera.distance == 0.2)
        camera.zoom(factor: 1e9)
        #expect(camera.distance == 500)
    }

    @Test func panMovesTheTargetNotTheDistance() {
        var camera = OrbitCamera.initial
        let before = camera.target
        camera.pan(dx: 0.1, dy: 0.05)
        #expect(simd_distance(camera.target, before) > 0.1)
        #expect(abs(simd_distance(camera.position, camera.target) - camera.distance) < 1e-4)
    }

    @Test func projectionMapsNearAndFarToZeroAndOne() {
        let projection = OrbitCamera.initial.projection(aspect: 1.5, near: 0.1, far: 100)
        let near = projection * SIMD4(0, 0, -0.1, 1)
        let far = projection * SIMD4(0, 0, -100, 1)
        #expect(abs(near.z / near.w) < 1e-5)
        #expect(abs(far.z / far.w - 1) < 1e-5)
    }
}

@Suite struct ViewportSceneTests {
    @Test func readsShapesFromTheModel() {
        let scene = ViewportScene(graph: FlowKinds.starterGraph(), registry: FlowKinds.registry, selection: nil)
        #expect(scene.shapes?.bodies.map(\.id) == ["body1"])
        #expect(scene.selection == nil)
    }

    @Test func marksTheSelection() {
        let scene = ViewportScene(graph: FlowKinds.starterGraph(), registry: FlowKinds.registry, selection: "body1")
        #expect(scene.selection == "body1")
    }
}
