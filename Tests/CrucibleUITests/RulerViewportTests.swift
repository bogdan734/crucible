import CrucibleCAD
import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import CrucibleGeometry
import Foundation
import MetalKit
import Testing
import simd

@testable import CrucibleUI

/// Points found on the surface in the off-screen viewport, and the ruler drawn between them. Set CRUCIBLE_SNAPSHOT_DIR to keep
/// the images.
@MainActor @Suite(.serialized) struct RulerViewportTests {
    private let width = 480
    private let height = 320
    private let aspect: Float = 480.0 / 320.0
    private let registry = FlowKinds.registry
    private let context: GPUContext

    init() throws { context = try GPUContext() }

    private func renderer() throws -> ViewportRenderer {
        try ViewportRenderer(context: context, view: MTKView(frame: CGRect(x: 0, y: 0, width: width, height: height)))
    }

    /// One block 0.6 m on a side, standing at (0, 0, 1) with its centre.
    private func block() throws -> ModelGraph {
        let values: [ParamKey: ParamValue] = ["z": .number(1), "sizeX": .number(0.6), "sizeY": .number(0.6), "sizeZ": .number(0.6)]
        return try ModelGraph().applying(.add(Component(id: "block", kind: "box", name: "block", values: values)), registry: registry).graph
    }

    /// From +x at 3 m, or from −x when `behind`.
    private func camera(behind: Bool = false) -> OrbitCamera {
        OrbitCamera(target: [0, 0, 1], distance: 3, yaw: behind ? .pi : 0, pitch: 0)
    }

    /// Where a world point lands in the picture, in pixels from its top left corner.
    private func pixel(of point: SIMD3<Float>, seenFrom camera: OrbitCamera) -> (x: Int, y: Int) {
        let clip = camera.projection(aspect: aspect) * camera.viewMatrix() * SIMD4(point, 1)
        let ndc = SIMD2(clip.x, clip.y) / clip.w
        return (Int(((ndc.x + 1) / 2 * Float(width)).rounded()), Int(((1 - ndc.y) / 2 * Float(height)).rounded()))
    }

    private func isAmber(_ colour: (r: Int, g: Int, b: Int)) -> Bool {
        colour.r > 200 && colour.g > 120 && colour.g < 230 && colour.b < 130
    }

    @Test func aClickFindsThePointOnTheSurfaceWithinAFewMicrometres() throws {
        let renderer = try renderer()
        renderer.camera = camera()
        renderer.scene = ViewportScene(graph: try block(), registry: registry, selection: nil)
        let reach = tan(renderer.camera.fieldOfView / 2) * (3 - 0.3)  // from the camera to the face, along the view
        for ndc in [SIMD2<Float>(0, 0), [0.2, -0.1], [-0.15, 0.1]] {
            let hit = try #require(renderer.hit(ndc: ndc, aspect: aspect), "\(ndc)")
            let expected = SIMD3<Float>(0.3, ndc.x * aspect * reach, 1 + ndc.y * reach)
            #expect(simd_distance(hit.point, expected) < 1e-5, "\(ndc): found \(hit.point), the face is at \(expected)")
        }
    }

    @Test func twoOppositeFacesOfTheBlockMeasureItsSide() throws {
        let renderer = try renderer()
        renderer.scene = ViewportScene(graph: try block(), registry: registry, selection: nil)
        var ruler = Ruler()
        for behind in [false, true] {
            renderer.camera = camera(behind: behind)
            ruler.place(try #require(renderer.hit(ndc: [0, 0], aspect: aspect)).point)
        }
        let delta = try #require(ruler.delta)
        #expect(abs(delta.x + 0.6) < 1e-5, "from the face at x = 0.3 to the one at −0.3: \(delta)")
        #expect(abs(delta.y) < 1e-5 && abs(delta.z) < 1e-5, "straight across: \(delta)")
        #expect(abs(try #require(ruler.distance) - 0.6) < 1e-5)
        #expect(RulerControl.text(for: ruler) == "600 мм  ·  Δx -600  Δy 0  Δz 0")
    }

    @Test func theRulerIsDrawnOverTheModelEvenWhereItsPointIsHiddenBehindIt() throws {
        let renderer = try renderer()
        renderer.camera = camera()
        let graph = try block()
        renderer.scene = ViewportScene(graph: graph, registry: registry, selection: nil)
        let plain = try #require(renderer.snapshot(width: width, height: height))

        // The first point is on the face towards the camera; the second on the face behind the block.
        let near = SIMD3<Float>(0.3, -0.2, 0.9), far = SIMD3<Float>(-0.3, 0.2, 1.1)
        var ruler = Ruler()
        ruler.place(near)
        ruler.place(far)
        renderer.scene = ViewportScene(graph: graph, registry: registry, selection: nil, ruler: ruler)
        let measured = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(plain, name: "ruler-off")
        dumpSnapshot(measured, name: "ruler-on")

        for (name, point) in [("first", near), ("second, behind the block", far)] {
            let at = pixel(of: point, seenFrom: camera())
            #expect(isAmber(measured.pixel(at.x, at.y)), "the \(name) point is marked: \(measured.pixel(at.x, at.y)) at \(at)")
            #expect(!isAmber(plain.pixel(at.x, at.y)), "and was not before: \(plain.pixel(at.x, at.y))")
        }
        let from = pixel(of: near, seenFrom: camera()), to = pixel(of: far, seenFrom: camera())
        let middle = (x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        #expect(isAmber(measured.pixel(middle.x, middle.y)), "the line runs between them: \(measured.pixel(middle.x, middle.y)) at \(middle)")
    }

    @Test func aRulerWithNoPointYetChangesNothing() throws {
        let renderer = try renderer()
        renderer.camera = camera()
        let graph = try block()
        renderer.scene = ViewportScene(graph: graph, registry: registry, selection: nil)
        let plain = try #require(renderer.snapshot(width: width, height: height))
        renderer.scene = ViewportScene(graph: graph, registry: registry, selection: nil, ruler: Ruler())
        let waiting = try #require(renderer.snapshot(width: width, height: height))
        #expect(plain.bgra == waiting.bgra)
    }

    @Test func whileMeasuringTheMoveArrowsOfTheSelectionAreHidden() throws {
        let graph = try block()
        #expect(ViewportScene(graph: graph, registry: registry, selection: "block").gizmo != nil)
        #expect(ViewportScene(graph: graph, registry: registry, selection: "block", ruler: Ruler()).gizmo == nil, "a click must not grab an arrow")
    }
}

/// A part built by FreeCAD, measured from its mesh.
@MainActor @Suite(.serialized, .enabled(if: CADEngine.isAvailable(), "vendor/FreeCAD.app is not installed")) struct RulerCADTests {
    @Test func aCADPartIsMeasuredAcrossItsFacesToAHundredthOfAMillimetre() async throws {
        let store = ProjectStore(registry: FlowKinds.registry)
        let builder = CADPartBuilder()
        let parts = CADPartsModel(store: store, builder: builder)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "Труба")), origin: .cli)
        let made = await parts.newPart(into: nil)
        await builder.stop()
        #expect(made == .done("cad_part1"), "a cube of 20 mm")

        let scene = ViewportScene(graph: store.graph, registry: store.registry, selection: nil)
        let bounds = try #require(scene.shapes?.bounds)
        let renderer = try ViewportRenderer(context: try GPUContext(), view: MTKView(frame: CGRect(x: 0, y: 0, width: 480, height: 320)))
        renderer.scene = scene
        var ruler = Ruler()
        for behind in [false, true] {
            renderer.camera = OrbitCamera(target: SIMD3<Float>(bounds.center), distance: 0.3, yaw: behind ? .pi : 0, pitch: 0)
            ruler.place(try #require(renderer.hit(ndc: [0, 0], aspect: 480.0 / 320.0), "the cube is in view").point)
        }
        let delta = try #require(ruler.delta)
        #expect(abs(delta.x + 0.02) < 1e-5, "the cube is 20 mm: \(delta)")
        #expect(abs(delta.y) < 1e-5 && abs(delta.z) < 1e-5, "\(delta)")
        #expect(RulerControl.text(for: ruler).hasPrefix("20 мм"), "\(RulerControl.text(for: ruler))")
    }
}
