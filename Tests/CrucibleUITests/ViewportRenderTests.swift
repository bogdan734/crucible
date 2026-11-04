import AppKit
import CrucibleCore
import CrucibleFlow
import CrucibleGPU
import ImageIO
import MetalKit
import Testing
import UniformTypeIdentifiers

@testable import CrucibleUI

/// Renders the viewport off screen on the real GPU. Set CRUCIBLE_SNAPSHOT_DIR to also write the images as PNG files.
@MainActor @Suite(.serialized) struct ViewportRenderTests {
    private let width = 480
    private let height = 320

    private func renderer() throws -> ViewportRenderer {
        let view = MTKView(frame: CGRect(x: 0, y: 0, width: width, height: height))
        return try ViewportRenderer(context: try GPUContext(), view: view)
    }

    private func dump(_ image: RenderedImage, name: String) {
        guard let directory = ProcessInfo.processInfo.environment["CRUCIBLE_SNAPSHOT_DIR"],
            let provider = CGDataProvider(data: Data(image.bgra) as CFData),
            let cgImage = CGImage(
                width: image.width, height: image.height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: image.width * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent),
            let destination = CGImageDestinationCreateWithURL(
                URL(fileURLWithPath: directory).appendingPathComponent("\(name).png") as CFURL, UTType.png.identifier as CFString, 1, nil)
        else { return }
        CGImageDestinationAddImage(destination, cgImage, nil)
        CGImageDestinationFinalize(destination)
    }

    @Test func drawsTheBodyOverTheBackground() throws {
        let renderer = try renderer()
        renderer.scene = ViewportScene(graph: FlowKinds.starterGraph(), registry: FlowKinds.registry, selection: nil)
        let image = try #require(renderer.snapshot(width: width, height: height))
        dump(image, name: "viewport-starter")

        let corner = image.pixel(3, 3)
        #expect(abs(corner.r - 14) <= 2 && abs(corner.g - 16) <= 2 && abs(corner.b - 20) <= 2)

        let centre = image.pixel(width / 2, height / 2)
        #expect(centre.b > centre.r && centre.b > 80, "the sphere is blue and lit, got \(centre)")
    }

    @Test func selectedBodyIsAmber() throws {
        let renderer = try renderer()
        renderer.scene = ViewportScene(graph: FlowKinds.starterGraph(), registry: FlowKinds.registry, selection: "body1")
        let image = try #require(renderer.snapshot(width: width, height: height))
        dump(image, name: "viewport-selected")
        let centre = image.pixel(width / 2, height / 2)
        #expect(centre.r > centre.b && centre.r > 100, "the selected body is amber, got \(centre)")
    }

    @Test func drawsTheFloorGridAndEveryShape() throws {
        let renderer = try renderer()
        var graph = FlowKinds.starterGraph()
        for (id, shape, x) in [("body2", "cylinder", 2.0), ("body3", "box", -2.0)] {
            let body = Component(
                id: ComponentID(id), kind: "primitive", name: id, parent: "tunnel",
                values: ["shape": .choice(shape), "x": .number(x)])
            graph = try graph.applying(.add(body), registry: FlowKinds.registry).graph
        }
        renderer.scene = ViewportScene(graph: graph, registry: FlowKinds.registry, selection: nil)
        renderer.camera.orbit(deltaYaw: 0, deltaPitch: 0.5)
        let image = try #require(renderer.snapshot(width: width, height: height))
        dump(image, name: "viewport-three-shapes")

        let background = (r: 14, g: 16, b: 20)
        var changed = 0
        for y in 0..<height {
            for x in 0..<width {
                let p = image.pixel(x, y)
                if abs(p.r - background.r) + abs(p.g - background.g) + abs(p.b - background.b) > 12 { changed += 1 }
            }
        }
        #expect(changed > width * height / 20, "bodies and grid cover a visible part of the image: \(changed)")
    }
}
