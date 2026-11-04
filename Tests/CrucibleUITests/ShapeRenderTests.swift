import AppKit
import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import CrucibleGeometry
import Foundation
import MetalKit
import Testing
import simd

@testable import CrucibleUI

/// Ray-marched shapes in the off-screen viewport. Set CRUCIBLE_SNAPSHOT_DIR to keep the images.
@MainActor @Suite(.serialized) struct ShapeRenderTests {
    private let width = 480
    private let height = 320
    private let registry = FlowKinds.registry
    private let context: GPUContext

    init() throws { context = try GPUContext() }

    private func renderer() throws -> ViewportRenderer {
        try ViewportRenderer(context: context, view: MTKView(frame: CGRect(x: 0, y: 0, width: width, height: height)))
    }

    private func graph(_ commands: [Command]) throws -> ModelGraph {
        var graph = ModelGraph()
        for command in commands { graph = try graph.applying(command, registry: registry).graph }
        return graph
    }

    private func node(_ id: ComponentID, _ kind: String, parent: ComponentID? = nil, _ values: [ParamKey: ParamValue]) -> Command {
        .add(Component(id: id, kind: kind, name: id.raw, parent: parent, values: values))
    }

    /// A sphere on the left (y = −1), a group with a plate on the right (y = +1), seen from +x.
    private func pair() throws -> ModelGraph {
        try graph([
            node("ball", "sphere", ["y": .number(-1), "z": .number(1), "radius": .number(0.4)]),
            node("rig", "group", ["y": .number(1), "z": .number(1)]),
            node("plate", "box", parent: "rig", ["sizeX": .number(0.6), "sizeY": .number(0.6), "sizeZ": .number(0.6)]),
        ])
    }

    private let side = OrbitCamera(target: [0, 0, 1], distance: 5, yaw: 0, pitch: 0)

    private func pixel(_ image: RenderedImage, ndc: SIMD2<Float>) -> (r: Int, g: Int, b: Int) {
        image.pixel(Int((ndc.x + 1) / 2 * Float(width)), Int((1 - ndc.y) / 2 * Float(height)))
    }

    @Test func sphereSilhouetteMatchesProjection() throws {
        let renderer = try renderer()
        renderer.camera = OrbitCamera(target: [0, 0, 1], distance: 4, yaw: 0.3, pitch: 0.25)
        let empty = try #require(renderer.snapshot(width: width, height: height))
        renderer.scene = ViewportScene(
            graph: try graph([node("ball", "sphere", ["z": .number(1), "radius": .number(0.5)])]), registry: registry,
            selection: nil)
        let image = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(image, name: "shape-sphere")

        let row = height / 2
        let covered = (0..<width).filter { x in
            let a = image.pixel(x, row)
            let b = empty.pixel(x, row)
            return abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b) > 24
        }
        let radius = tan(asin(0.5 / 4.0)) / tan(Double(renderer.camera.fieldOfView) / 2) * Double(height) / 2
        let span = Double((covered.max() ?? 0) - (covered.min() ?? 0) + 1)
        #expect(abs(span - 2 * radius) <= 3, "silhouette \(span) px against \(2 * radius) px")
    }

    @Test func pickReturnsNode() throws {
        let renderer = try renderer()
        renderer.camera = side
        renderer.scene = ViewportScene(graph: try pair(), registry: registry, selection: nil)
        let aspect = Float(width) / Float(height)
        let offset = Float(0.2 / tan(0.35) / 1.5)
        #expect(renderer.pick(ndc: [-offset, 0], aspect: aspect) == "ball")
        #expect(renderer.pick(ndc: [offset, 0], aspect: aspect) == "plate")
        #expect(renderer.pick(ndc: [0, 0.9], aspect: aspect) == nil)
    }

    @Test func selectionTintsOnlySelected() throws {
        let renderer = try renderer()
        renderer.camera = side
        renderer.scene = ViewportScene(graph: try pair(), registry: registry, selection: "ball")
        let image = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(image, name: "shape-selected")
        let offset = Float(0.2 / tan(0.35) / 1.5)
        let ball = pixel(image, ndc: [-offset, 0])
        let plate = pixel(image, ndc: [offset, 0])
        #expect(ball.r > ball.b + 40, "the selected ball is amber, got \(ball)")
        #expect(plate.b > plate.r, "the plate keeps its colour, got \(plate)")
    }

    @Test func everyPresetDraws() throws {
        let renderer = try renderer()
        let empty = try #require(renderer.snapshot(width: width, height: height))
        for preset in ShapePresets.all {
            var graph = ModelGraph()
            graph = try graph.applying(preset.make(nil, graph).command, registry: registry).graph
            let bounds = try #require(ViewportScene(graph: graph, registry: registry, selection: nil).shapes?.bounds)
            let size = Float(simd_length(bounds.size))
            renderer.camera = OrbitCamera(target: SIMD3<Float>(bounds.center), distance: 1.6 * size, yaw: -0.7, pitch: 0.32)
            renderer.scene = ViewportScene(graph: graph, registry: registry, selection: nil)
            let image = try #require(renderer.snapshot(width: width, height: height))
            dumpSnapshot(image, name: "preset-\(preset.id)")
            var covered = 0
            for k in stride(from: 0, to: image.bgra.count, by: 4) where abs(Int(image.bgra[k]) - Int(empty.bgra[k])) > 20 { covered += 1 }
            #expect(covered > width * height / 25, "\(preset.title) covers \(covered) pixels")
        }
    }

    @Test func numberEditDoesNotRecompile() throws {
        let renderer = try renderer()
        var model = try pair()
        renderer.scene = ViewportScene(graph: model, registry: registry, selection: nil)
        let compiled = context.compilations
        model = try model.applying(.set("ball", "radius", .number(0.6)), registry: registry).graph
        renderer.scene = ViewportScene(graph: model, registry: registry, selection: "ball")
        #expect(context.compilations == compiled)
        model = try model.applying(.set("plate", "mode", .choice("cut")), registry: registry).graph
        renderer.scene = ViewportScene(graph: model, registry: registry, selection: nil)
        #expect(context.compilations > compiled)
    }
}
