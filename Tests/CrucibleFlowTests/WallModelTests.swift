import Foundation
import Testing
import simd

@testable import CrucibleFlow

@Suite(.serialized) struct WallModelTests {
    /// A uniform stream just started over a plate: in one wall pass the 16 cells over it hand the plate the law of
    /// the wall's stress along the stream (area 1 each, u_tau by Spalding's law half a cell out) and nothing across
    /// it; the pass may run any number of times.
    @Test func wallTakesTheLawOfTheWall() throws {
        let grid = GridSize(nx: 4, ny: 8, nz: 4)
        let tau = 0.500_01
        let settings = FlowSettings(tau: tau, collision: .regularized, smagorinsky: 0.17, wallModel: true)
        let solver = try makeSolver(grid, .fp32, settings)
        try solver.setCells { p in p.y == 0 ? (.solid, 1) : p.y == grid.ny - 1 ? (.solid, 2) : (.fluid, 0) }
        solver.initialize(field: Array(repeating: SIMD4(1, 0.05, 0.015, 0.01), count: grid.cells))
        for _ in 0..<3 { solver.applyWalls() }
        let along = SIMD3<Double>(0.05, 0, 0.01)
        let speed = simd_length(along)
        let nu = (tau - 0.5) / 3
        // u_tau where y u_tau / nu is Spalding's y+ for u+ = U / u_tau.
        var (low, high) = (1e-6, speed)
        for _ in 0..<100 {
            let utau = (low + high) / 2
            let x = 0.41 * speed / utau
            let yPlus = speed / utau + exp(-0.41 * 5.2) * (exp(x) - 1 - x - x * x / 2 - x * x * x / 6)
            if 0.5 * utau / nu < yPlus { low = utau } else { high = utau }
        }
        let expected = 16 * low * low * along / speed
        let force = try #require(solver.forces()[1]).force
        let tangential = SIMD3(force.x, 0, force.z)
        #expect(simd_length(tangential - expected) < 2e-3 * simd_length(expected), "plate takes \(tangential), law \(expected)")
    }

    @Test func resolvedWallStaysNoSlip() throws {
        func couette(_ wallModel: Bool) throws -> [Float] {
            let solver = try makeSolver(GridSize(nx: 4, ny: 18, nz: 1), .fp32, FlowSettings(tau: 0.8, wallModel: wallModel))
            try solver.setCells(motions: [2: BodyMotion(velocity: [0.05, 0, 0])]) { p in
                p.y == 0 ? (.solid, 1) : p.y == 17 ? (.solid, 2) : (.fluid, 0)
            }
            solver.initialize()
            solver.step(6000)
            let snapshot = solver.snapshot()
            return (1...16).map { snapshot.u[snapshot.index(0, $0, 0)].x }
        }
        let worst = zip(try couette(true), try couette(false)).map { abs($0 - $1) }.max() ?? 1
        #expect(worst < 0.005 * 0.05, "profiles differ by \(worst)")
    }

    /// The sliding walls take back what they add, cell by cell: the mass changes no more than FP32 rounding
    /// changes it without the model (about 3e-5 in 2000 steps of a sheared channel).
    @Test func massConserved() throws {
        func drift(_ wallModel: Bool) throws -> Double {
            let grid = GridSize(nx: 16, ny: 18, nz: 8)
            let settings = FlowSettings(tau: 0.500_01, collision: .regularized, smagorinsky: 0.17, wallModel: wallModel)
            let solver = try makeSolver(grid, .fp32, settings)
            try solver.setCells(motions: [2: BodyMotion(velocity: [0.06, 0, 0.02])]) { p in
                p.y == 0 ? (.solid, 1) : p.y == grid.ny - 1 ? (.solid, 2) : (.fluid, 0)
            }
            solver.initialize()
            func mass() -> Double {
                let snapshot = solver.snapshot()
                return snapshot.rho.indices.filter { snapshot.rho[$0] > 0 }.map { Double(snapshot.rho[$0]) }.reduce(0, +)
            }
            let before = mass()
            solver.step(2000)
            return mass() / before - 1
        }
        let (modelled, plain) = (try drift(true), try drift(false))
        #expect(abs(modelled - plain) < 3e-6, "mass drifts by \(modelled) with the model, \(plain) without")
    }
}
