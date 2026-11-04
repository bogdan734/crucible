import Foundation
import Testing
import simd

@testable import CrucibleFlow

@Suite(.serialized) struct CollisionTests {
    /// At tau = 7/8 the regularized collision relaxes the odd modes as TRT with Lambda = 3/16, where half-way
    /// bounce-back puts the wall exactly halfway: the CPU reference is exact to 1e-11 there (0.2–0.4 % off at
    /// tau 0.6 and 1). The force is large enough for FP32: at 1e-6 rounding of each step's push alone costs 0.7 %.
    @Test func regularizedKeepsPoiseuille() throws {
        let force = 1e-4
        let ny = 18
        let tau = 0.875
        let solver = try makeSolver(
            GridSize(nx: 4, ny: ny, nz: 1), .fp32, FlowSettings(tau: tau, collision: .regularized, force: [force, 0, 0]))
        try solver.setCells { p in p.y == 0 ? (.solid, 1) : p.y == ny - 1 ? (.solid, 2) : (.fluid, 0) }
        solver.initialize()
        solver.step(2500)
        let snapshot = solver.snapshot()
        let nu = (tau - 0.5) / 3
        var error = 0.0
        var norm = 0.0
        for y in 1...16 {
            let exact = force / (2 * nu) * (Double(y) - 0.5) * (16.5 - Double(y))
            error += pow(Double(snapshot.u[snapshot.index(0, y, 0)].x) - exact, 2)
            norm += exact * exact
        }
        #expect((error / norm).squareRoot() < 1e-3, "relative L2 \((error / norm).squareRoot())")
    }

    /// A density checkerboard (-1)^(x+y+z) in a uniform stream at tau near 1/2: how much of it is left after 10 steps.
    private func checkerboardLeft(_ collision: Collision) throws -> Double {
        let n = 16
        let solver = try makeSolver(GridSize(nx: n, ny: n, nz: n), .fp32, FlowSettings(tau: 0.5001, collision: collision))
        try solver.setCells { _ in (.fluid, 0) }
        var field: [SIMD4<Float>] = []
        for z in 0..<n {
            for y in 0..<n {
                for x in 0..<n { field.append(SIMD4(1 + 1e-3 * ((x + y + z) % 2 == 0 ? 1 : -1), 0.05, 0, 0)) }
            }
        }
        solver.initialize(field: field)
        func amplitude() -> Double {
            let snapshot = solver.snapshot()
            var sum = 0.0
            for z in 0..<n {
                for y in 0..<n {
                    for x in 0..<n {
                        let sign = (x + y + z) % 2 == 0 ? 1.0 : -1.0
                        sum += sign * (Double(snapshot.rho[snapshot.index(x, y, z)]) - 1)
                    }
                }
            }
            return abs(sum) / Double(n * n * n)
        }
        let start = amplitude()
        solver.step(10)
        return amplitude() / start
    }

    @Test func regularizedDampsCheckerboard() throws {
        let regularized = try checkerboardLeft(.regularized)
        let srt = try checkerboardLeft(.srt)
        #expect(regularized < 1e-3, "regularized keeps \(regularized)")
        #expect(srt > 0.1, "SRT keeps \(srt)")
    }

    @Test func regularizedTaylorGreen() throws {
        let n = 64
        let tau = 0.6
        let u0 = 0.02
        let k = 2 * Double.pi / Double(n)
        let solver = try makeSolver(GridSize(nx: n, ny: n, nz: 1), .fp32, FlowSettings(tau: tau, collision: .regularized))
        try solver.setCells { _ in (.fluid, 0) }
        var field: [SIMD4<Float>] = []
        for y in 0..<n {
            for x in 0..<n {
                let (sx, sy) = (k * Double(x), k * Double(y))
                let pressure = -u0 * u0 / 4 * (cos(2 * sx) + cos(2 * sy))
                field.append(SIMD4(Float(1 + 3 * pressure), Float(u0 * sin(sx) * cos(sy)), Float(-u0 * cos(sx) * sin(sy)), 0))
            }
        }
        solver.initialize(field: field)
        func energy() -> Double { solver.snapshot().u.map { Double(simd_length_squared($0)) }.reduce(0, +) }
        let start = energy()
        let steps = 400
        solver.step(steps)
        let expected = start * exp(-4 * (tau - 0.5) / 3 * k * k * Double(steps))
        #expect(abs(energy() / expected - 1) < 0.02, "energy ratio \(energy() / expected)")
    }
}
