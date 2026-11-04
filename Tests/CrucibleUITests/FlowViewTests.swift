import CrucibleCore
import CrucibleGPU
import MetalKit
import Testing
import simd

@testable import CrucibleFlow
@testable import CrucibleUI

@Suite struct ColormapTests {
    @Test func monotoneLightness() {
        var last: Float = -1
        for i in 0...100 {
            let c = Colormap.viridis(Float(i) / 100)
            let lightness = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
            #expect(lightness > last)
            last = lightness
        }
    }

    @Test func clampsOutsideTheRange() {
        #expect(Colormap.viridis(-1) == Colormap.viridis(0))
        #expect(Colormap.viridis(2) == Colormap.viridis(1))
    }
}

@Suite struct StreamlineTests {
    private func field(solidAt wall: Int? = nil) -> FieldSnapshot {
        let grid = GridSize(nx: 20, ny: 5, nz: 5)
        var rho = [Float](repeating: 1, count: grid.cells)
        if let wall {
            for z in 0..<5 { for y in 0..<5 { rho[wall + 20 * (y + 5 * z)] = 0 } }
        }
        return FieldSnapshot(grid: grid, stride: 1, rho: rho, u: Array(repeating: [0.05, 0, 0], count: grid.cells))
    }

    @Test func uniformFlowStraightLines() throws {
        let line = try #require(Streamlines.trace(field(), from: [[1, 2, 2]]).first)
        #expect(line.count > 30)
        #expect(line.allSatisfy { abs($0.y - 2) < 1e-5 && abs($0.z - 2) < 1e-5 })
        #expect((line.last?.x ?? 0) > 18)
    }

    @Test func stopsBeforeAWall() throws {
        let line = try #require(Streamlines.trace(field(solidAt: 10), from: [[1, 2, 2]]).first)
        #expect((line.last?.x ?? 99) < 10)
    }
}

@MainActor @Suite(.serialized) struct FlowOverlayRenderTests {
    @Test func overlayShowsSliceAndStreamlines() async throws {
        let simulation = TunnelSimulation(context: try GPUContext(), cells: [.look: 120_000])
        let outcome = try await simulation.outcome(FlowKinds.starterGraph(), target: "tunnel", fidelity: .look) { _ in }
        let overlay = FlowOverlay(outcome: outcome)
        #expect(overlay.slice.width == outcome.field.grid.nx && overlay.slice.height == outcome.field.grid.nz)
        #expect(overlay.streamlines.filter { $0.count > 10 }.count >= 5)

        let view = MTKView(frame: CGRect(x: 0, y: 0, width: 480, height: 320))
        let renderer = try ViewportRenderer(context: try GPUContext(), view: view)
        renderer.scene = ViewportScene(graph: FlowKinds.starterGraph(), registry: FlowKinds.registry, selection: nil)
        renderer.camera = OrbitCamera(target: [1.5, 0, 1.5], distance: 14, yaw: -1.4, pitch: 0.15)
        let plain = try #require(renderer.snapshot(width: 480, height: 320))
        renderer.overlay = overlay
        let withFlow = try #require(renderer.snapshot(width: 480, height: 320))
        dumpSnapshot(withFlow, name: "viewport-flow")

        var changed = 0
        for k in stride(from: 0, to: plain.bgra.count, by: 4) {
            let difference = abs(Int(plain.bgra[k]) - Int(withFlow.bgra[k])) + abs(Int(plain.bgra[k + 1]) - Int(withFlow.bgra[k + 1]))
            if difference > 30 { changed += 1 }
        }
        #expect(changed > 480 * 320 / 10, "the slice covers a visible part of the view: \(changed) pixels")
    }
}
