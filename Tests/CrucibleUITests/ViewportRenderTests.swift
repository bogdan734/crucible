import AppKit
import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import MetalKit
import Testing

@testable import CrucibleUI

/// Renders the viewport off screen on the real GPU. Set CRUCIBLE_SNAPSHOT_DIR to also write the images as PNG files.
@MainActor @Suite(.serialized) struct ViewportRenderTests {
    private let width = 480
    private let height = 320

    private func renderer() throws -> ViewportRenderer {
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        return try ViewportRenderer(context: try GPUContext(), view: view)
    }

    /// True where `pixel` of row `row` is the backdrop: its gradient there, to a shade.
    private func isBackdrop(_ pixel: (r: Int, g: Int, b: Int), row: Int) -> Bool {
        let (top, bottom) = ViewportBackground.cad.gradient
        let t = Float(row) + 0.5
        let colour = (top + (bottom - top) * (t / Float(height))) * 255
        return abs(Float(pixel.r) - colour.x) + abs(Float(pixel.g) - colour.y) + abs(Float(pixel.b) - colour.z) < 12
    }

    @Test func theDarkBackdropAndItsGridAreDrawnWhenAsked() throws {
        let renderer = try renderer()
        renderer.scene = ViewportScene(graph: FlowKinds.starterGraph(), registry: FlowKinds.registry, selection: nil)
        renderer.navigator.background = .dark
        let image = try #require(renderer.snapshot(width: width, height: height))
        let corner = image.pixel(3, 3)
        #expect(corner.r < 40 && corner.g < 45 && corner.b < 55, "\(corner)")
    }

    @Test func drawsTheBodyOverTheBackground() throws {
        let renderer = try renderer()
        renderer.scene = ViewportScene(graph: FlowKinds.starterGraph(), registry: FlowKinds.registry, selection: nil)
        let image = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(image, name: "viewport-starter")

        // The light gradient of a CAD view: bluer and darker at the top than at the bottom.
        let (top, bottom) = (image.pixel(3, 3), image.pixel(3, height - 4))
        #expect(isBackdrop(top, row: 3) && isBackdrop(bottom, row: height - 4), "\(top) \(bottom)")
        #expect(bottom.r > top.r + 25 && top.b > top.r, "\(top) \(bottom)")

        let centre = image.pixel(width / 2, height / 2)
        #expect(centre.b > centre.r && centre.b > 80, "the sphere is blue and lit, got \(centre)")
    }

    @Test func selectedBodyIsAmber() throws {
        let renderer = try renderer()
        renderer.scene = ViewportScene(graph: FlowKinds.starterGraph(), registry: FlowKinds.registry, selection: "body1")
        let image = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(image, name: "viewport-selected")
        let centre = image.pixel(width / 2, height / 2)
        #expect(centre.r > centre.b && centre.r > 100, "the selected body is amber, got \(centre)")
    }

    @Test func drawsTheFloorGridAndEveryShape() throws {
        let renderer = try renderer()
        var graph = FlowKinds.starterGraph()
        for (id, kind, x) in [("body2", "cylinder", 2.0), ("body3", "box", -2.0)] {
            let body = Component(
                id: ComponentID(id), kind: kind, name: id, parent: "tunnel", values: ["x": .number(x), "z": .number(0.75)])
            graph = try graph.applying(.add(body), registry: FlowKinds.registry).graph
        }
        renderer.scene = ViewportScene(graph: graph, registry: FlowKinds.registry, selection: nil)
        renderer.camera.orbit(deltaYaw: 0, deltaPitch: 0.5)
        let image = try #require(renderer.snapshot(width: width, height: height))
        dumpSnapshot(image, name: "viewport-three-shapes")

        var changed = 0
        for y in 0..<height {
            for x in 0..<width {
                let p = image.pixel(x, y)
                if !isBackdrop(p, row: y) { changed += 1 }
            }
        }
        #expect(changed > width * height / 20, "bodies and grid cover a visible part of the image: \(changed)")
    }
}
