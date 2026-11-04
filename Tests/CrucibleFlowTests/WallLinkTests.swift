import CrucibleGPU
import Foundation
import Testing
import simd

@testable import CrucibleFlow

@Suite(.serialized) struct WallLinkTests {
    @Test func linkPassIdempotent() throws {
        let solver = try makeSolver(GridSize(nx: 4, ny: 18, nz: 1), .fp32, FlowSettings(tau: 0.9, force: [1e-6, 0, 0]))
        try solver.setCells(motions: [2: BodyMotion(velocity: [0.02, 0, 0])]) { p in
            p.y == 0 ? (.solid, 1) : p.y == 17 ? (.solid, 2) : (.fluid, 0)
        }
        solver.initialize()
        solver.step(200)
        let before = solver.snapshot()
        solver.applyWalls()
        let after = solver.snapshot()
        #expect(before.u == after.u && before.rho == after.rho)
        #expect(solver.linkCount == 2 * 4 * 5)
    }

    /// DFG 2D-1 with a 12-cell cylinder: the wall placed where it really cuts each link beats the staircase.
    @Test func curvedWallBeatsStaircase() throws {
        let reference = 5.5795
        let staircase = try dfgDrag(diameter: 12, curved: false)
        let curved = try dfgDrag(diameter: 12, curved: true)
        let staircaseError = abs(staircase / reference - 1)
        let curvedError = abs(curved / reference - 1)
        #expect(curvedError < staircaseError, "curved \(curved), staircase \(staircase)")
        #expect(curvedError < 0.03, "curved wall cD \(curved)")
    }

    private func dfgDrag(diameter d: Int, curved: Bool) throws -> Double {
        let meanVelocity = 0.02
        let cellsPerMetre = Double(d) / 0.1
        let ny = Int((0.41 * cellsPerMetre).rounded()) + 2
        let nx = Int((2.2 * cellsPerMetre).rounded())
        let centre = SIMD2<Double>(0.2 * cellsPerMetre, 0.2 * cellsPerMetre + 0.5)
        let radius = Double(d) / 2
        let settings = FlowSettings(
            tau: 3 * meanVelocity * Double(d) / 20 + 0.5, collision: .trt, inflow: .parabolicX(peak: 1.5 * meanVelocity))
        let solver = try makeSolver(GridSize(nx: nx, ny: ny, nz: 1), .fp32, settings)
        let walls = { (p: SIMD3<Double>) -> Double in
            min(simd_length(SIMD2(p.x, p.y) - centre) - radius, p.y - 0.5, Double(ny) - 1.5 - p.y)
        }
        try solver.setCells(motions: [2: BodyMotion(center: SIMD3(centre, 0))], distance: curved ? walls : nil) { p in
            if p.y == 0 || p.y == ny - 1 { return (.solid, 0) }
            if simd_length(SIMD2<Double>(Double(p.x), Double(p.y)) - centre) <= radius { return (.solid, 2) }
            return p.x == 0 ? (.inflow, 0) : p.x == nx - 1 ? (.outflow, 0) : (.fluid, 0)
        }
        solver.initialize()
        solver.step(Int(6 * Double(nx) / meanVelocity))
        let force = solver.forces()[2]?.force ?? .zero
        return force.x * 2 / (meanVelocity * meanVelocity * Double(d))
    }
}
