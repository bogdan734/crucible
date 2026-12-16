import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import CrucibleGeometry
import Foundation
import MetalKit
import Testing
import simd

@testable import CrucibleUI

/// A plane that cuts the model open in the off-screen viewport. Set CRUCIBLE_SNAPSHOT_DIR to keep the images.
@MainActor @Suite(.serialized) struct ViewportSectionTests {
    private let width = 480
    private let height = 320
    private let registry = FlowKinds.registry
    private let context: GPUContext

    init() throws { context = try GPUContext() }

    private func renderer() throws -> ViewportRenderer {
        try ViewportRenderer(context: context, view: MTKView(frame: CGRect(x: 0, y: 0, width: width, height: height)))
    }

    private func graph(_ boxes: [(id: ComponentID, y: Double)]) throws -> ModelGraph {
        var graph = ModelGraph()
        for box in boxes {
            let values: [ParamKey: ParamValue] = ["y": .number(box.y), "z": .number(1), "sizeX": .number(0.6), "sizeY": .number(0.6), "sizeZ": .number(0.6)]
            graph = try graph.applying(.add(Component(id: box.id, kind: "box", name: box.id.raw, values: values)), registry: registry).graph
        }
        return graph
    }

    /// Seen from +x with +y to the right, at 3 m.
    private let front = OrbitCamera(target: [0, 0, 1], distance: 3, yaw: 0, pitch: 0)
    private let aspect: Float = 480.0 / 320.0

    private func luminance(_ image: RenderedImage, _ x: Int, _ y: Int) -> Int {
        let (r, g, b) = image.pixel(x, y)
        return (r + g + b) / 3
    }

    /// How much the brightness varies over a window of the picture's middle: a flat face hardly does, a hatched one does.
    private func contrast(_ image: RenderedImage) -> Int {
        let values = (-20...20).flatMap { dy in (-20...20).map { dx in luminance(image, width / 2 + dx, height / 2 + dy) } }
        return (values.max() ?? 0) - (values.min() ?? 0)
    }

    @Test func whatLiesBeyondThePlaneIsNotDrawn() throws {
        let renderer = try renderer()
        renderer.camera = OrbitCamera(target: [0, 0, 1], distance: 5, yaw: 0, pitch: 0)
        let scene = try graph([("left", -1), ("right", 1)])
        let offset = Float(0.2 / tan(0.35) / 1.5)
        func covered(_ image: RenderedImage, _ ndcX: Float) -> Bool {
            // The background is a gradient: compare with it at the same height, left of everything.
            let empty = image.pixel(4, height / 2)
            let here = image.pixel(Int((ndcX + 1) / 2 * Float(width)), height / 2)
            return abs(here.r - empty.r) + abs(here.g - empty.g) + abs(here.b - empty.b) > 40
        }

        renderer.scene = ViewportScene(graph: scene, registry: registry, selection: nil)
        let whole = try #require(renderer.snapshot(width: width, height: height))
        #expect(covered(whole, -offset) && covered(whole, offset), "both boxes stand without a section")

        renderer.scene = ViewportScene(graph: scene, registry: registry, selection: nil, section: .init(axis: .y, offset: 0))
        let kept = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(kept, name: "section-beyond")
        #expect(covered(kept, -offset) && !covered(kept, offset), "the box at y = +1 is beyond the plane and goes")

        renderer.scene = ViewportScene(graph: scene, registry: registry, selection: nil, section: .init(axis: .y, offset: 0, flipped: true))
        let flipped = try #require(renderer.snapshot(width: width, height: height))
        #expect(!covered(flipped, -offset) && covered(flipped, offset), "flipped, the other side goes")
    }

    @Test func theSolidShowsAHatchedFaceWhereThePlaneCutsIt() throws {
        let renderer = try renderer()
        renderer.camera = front
        let scene = try graph([("block", 0)])
        renderer.scene = ViewportScene(graph: scene, registry: registry, selection: nil)
        let face = try #require(renderer.snapshot(width: width, height: height))
        renderer.scene = ViewportScene(graph: scene, registry: registry, selection: nil, section: .init(axis: .x, offset: 0))
        let cut = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(face, name: "section-face")
        dumpSnapshot(cut, name: "section-cap")
        #expect(contrast(face) < 12, "a plain face is smooth: \(contrast(face))")
        #expect(contrast(cut) > 30, "the cut face is hatched: \(contrast(cut))")
    }

    @Test func aClickOnTheCutFaceFindsThePartAndThePlane() throws {
        let renderer = try renderer()
        renderer.camera = front
        let scene = try graph([("block", 0)])
        renderer.scene = ViewportScene(graph: scene, registry: registry, selection: nil)
        let face = try #require(renderer.hit(ndc: [0, 0], aspect: aspect))
        #expect(face.node == "block" && abs(face.point.x - 0.3) < 1e-4, "the face of the box stands at x = 0.3: \(face.point)")

        renderer.scene = ViewportScene(graph: scene, registry: registry, selection: nil, section: .init(axis: .x, offset: 0.1))
        let cap = try #require(renderer.hit(ndc: [0, 0], aspect: aspect))
        #expect(cap.node == "block" && abs(cap.point.x - 0.1) < 1e-4, "the cut stands at x = 0.1: \(cap.point)")
        #expect(abs(cap.point.y) < 0.01 && abs(cap.point.z - 1) < 0.01, "and the click is at the middle of it: \(cap.point)")
    }

    @Test func aPartCutAwayEntirelyCannotBeClicked() throws {
        let renderer = try renderer()
        renderer.camera = OrbitCamera(target: [0, 0, 1], distance: 5, yaw: 0, pitch: 0)
        let scene = try graph([("left", -1), ("right", 1)])
        let offset = Float(0.2 / tan(0.35) / 1.5)
        renderer.scene = ViewportScene(graph: scene, registry: registry, selection: nil, section: .init(axis: .y, offset: 0))
        #expect(renderer.pick(ndc: [-offset, 0], aspect: aspect) == "left")
        #expect(renderer.pick(ndc: [offset, 0], aspect: aspect) == nil)
    }

    @Test func movingThePlaneDoesNotRecompileTheShapes() throws {
        let renderer = try renderer()
        let scene = try graph([("block", 0)])
        renderer.scene = ViewportScene(graph: scene, registry: registry, selection: nil)
        let compiled = context.compilations
        for offset in [0.1, 0.2] {
            renderer.scene = ViewportScene(graph: scene, registry: registry, selection: nil, section: .init(axis: .z, offset: offset))
            _ = renderer.snapshot(width: width, height: height)
        }
        #expect(context.compilations == compiled)
    }

    @Test func theClipTheShaderTakesPutsEachAxisAndSideWhereTheyBelong() {
        #expect(ViewportSection(axis: .x, offset: 2).clip == SIMD4(1, 0, 0, 2))
        #expect(ViewportSection(axis: .y, offset: 0.5, flipped: true).clip == SIMD4(0, -1, 0, -0.5), "flipped: the normal turns and so does the offset")
        #expect(ViewportSection(axis: .z, offset: -1).clip == SIMD4(0, 0, 1, -1))
    }
}
