import Foundation
import Testing
import simd

@testable import CrucibleFlow

@Suite(.serialized) struct WallModelTests {
    /// A uniform stream just started over two plates: no cell has any turbulent viscosity yet, so in the log layer
    /// no slide can carry the law of the wall's stress (it would need a gradient far above the cell's speed), and
    /// the walls stay put; the wall pass may run any number of times.
    @Test func uniformStreamDoesNotSlide() throws {
        func plate(_ wallModel: Bool) throws -> FieldSnapshot {
            let grid = GridSize(nx: 4, ny: 8, nz: 4)
            let settings = FlowSettings(tau: 0.500_01, collision: .regularized, smagorinsky: 0.17, wallModel: wallModel)
            let solver = try makeSolver(grid, .fp32, settings)
            try solver.setCells { p in p.y == 0 ? (.solid, 1) : p.y == grid.ny - 1 ? (.solid, 2) : (.fluid, 0) }
            solver.initialize(field: Array(repeating: SIMD4(1, 0.05, 0.015, 0.01), count: grid.cells))
            for _ in 0..<400 { solver.applyWalls() }
            return solver.snapshot()
        }
        let (modelled, plain) = (try plate(true), try plate(false))
        let worst = zip(modelled.u, plain.u).map { simd_length($0 - $1) }.max() ?? 1
        #expect(worst < 1e-7, "walls slid by \(worst)")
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
