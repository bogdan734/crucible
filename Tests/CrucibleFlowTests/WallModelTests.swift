import Foundation
import Testing
import simd

@testable import CrucibleFlow

@Suite(.serialized) struct WallModelTests {
    /// Spalding's u+ for y+ u+ = re, in double precision.
    private func spaldingUPlus(_ re: Double) -> Double {
        let (kappa, b) = (0.41, 5.2)
        func yPlus(_ up: Double) -> Double {
            let x = kappa * up
            return up + exp(-kappa * b) * (exp(x) - 1 - x - x * x / 2 - x * x * x / 6)
        }
        var (low, high) = (0.0, re.squareRoot())
        for _ in 0..<200 {
            let middle = (low + high) / 2
            if middle * yPlus(middle) > re { high = middle } else { low = middle }
        }
        return (low + high) / 2
    }

    /// Walls on the first and last y rows, periodic in x and z, the stream given everywhere at the start.
    private func plate(stream: SIMD3<Double>, tau: Double, wallModel: Bool) throws -> LBMSolver {
        let grid = GridSize(nx: 4, ny: 8, nz: 4)
        let settings = FlowSettings(tau: tau, collision: .regularized, smagorinsky: 0.17, wallModel: wallModel)
        let solver = try makeSolver(grid, .fp32, settings)
        try solver.setCells { p in p.y == 0 ? (.solid, 1) : p.y == grid.ny - 1 ? (.solid, 2) : (.fluid, 0) }
        solver.initialize(field: Array(repeating: SIMD4(1, Float(stream.x), Float(stream.y), Float(stream.z)), count: grid.cells))
        for _ in 0..<400 { solver.applyWalls() }
        return solver
    }

    /// Wall passes over a uniform stream: a wall sliding at u_s hands the cell next to it u_s / 3 of extra
    /// momentum along itself, so the slip read back must be what Spalding's law and the Smagorinsky gradient give.
    /// Momentum, not velocity: flow away from the wall also thins the cell. The slide follows its target with a
    /// time constant of 20 passes, so 400 passes settle it.
    @Test func slipFollowsSpalding() throws {
        let tau = 0.500_01
        let nu = (tau - 0.5) / 3
        let cs2 = 0.17 * 0.17
        for speed in [1e-4, 1e-3, 0.05] {
            let stream = SIMD3<Double>(speed, 0.3 * speed, 0.2 * speed)
            let modelled = try plate(stream: stream, tau: tau, wallModel: true).snapshot()
            let plain = try plate(stream: stream, tau: tau, wallModel: false).snapshot()
            let k = modelled.index(1, 1, 1)
            let slip = 3 * SIMD3<Double>(modelled.rho[k] * modelled.u[k] - plain.rho[k] * plain.u[k])
            let along = SIMD3<Double>(stream.x, 0, stream.z)
            let u = simd_length(along)
            let stress = pow(u / spaldingUPlus(0.5 * u / nu), 2)
            let gradient = 2 * stress / (nu + (nu * nu + 4 * cs2 * stress).squareRoot())
            let expected = min(max(0, u - 0.5 * gradient), 0.75 * u) / u * along
            #expect(simd_length(slip - expected) <= 2e-3 * u, "speed \(speed): slip \(slip), expected \(expected)")
        }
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
