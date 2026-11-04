import CrucibleGPU
import Foundation
import Testing
import simd

@testable import CrucibleFlow

func makeSolver(_ grid: GridSize, _ storage: Storage = .fp32, _ settings: FlowSettings) throws -> LBMSolver {
    let context = try GPUContext()
    var budget = context.defaultBudget()
    return try LBMSolver(context: context, grid: grid, storage: storage, settings: settings, budget: &budget)
}

@Suite(.serialized) struct LBMSolverTests {
    static func initial(_ p: SIMD3<Int>, size: Int) -> (Double, SIMD3<Double>) {
        let s = SIMD3<Double>(p) * (2 * Double.pi / Double(size))
        return (1 + 0.02 * sin(s.x) * cos(s.y), [0.03 * cos(s.z), 0.02 * sin(s.x), -0.025 * sin(s.y + s.z)])
    }

    /// Largest density and velocity differences after 60 steps on a periodic 12³ box.
    private func differenceFromReference(_ storage: Storage, _ collision: Collision) throws -> (rho: Double, u: Double) {
        let n = 12
        var reference = ReferenceLBM(nx: n, ny: n, nz: n, tau: 0.8, collision: collision) { Self.initial($0, size: n) }
        let gpu = try makeSolver(GridSize(nx: n, ny: n, nz: n), storage, FlowSettings(tau: 0.8, collision: collision))
        try gpu.setCells { _ in (.fluid, 0) }
        var field: [SIMD4<Float>] = []
        for z in 0..<n {
            for y in 0..<n {
                for x in 0..<n {
                    let (rho, u) = Self.initial([x, y, z], size: n)
                    field.append(SIMD4(Float(rho), Float(u.x), Float(u.y), Float(u.z)))
                }
            }
        }
        gpu.initialize(field: field)
        for _ in 0..<60 { reference.step() }
        gpu.step(60)
        let snapshot = gpu.snapshot()
        var rho = 0.0
        var u = 0.0
        for z in 0..<n {
            for y in 0..<n {
                for x in 0..<n {
                    let k = snapshot.index(x, y, z)
                    rho = max(rho, abs(Double(snapshot.rho[k]) - reference.density([x, y, z])))
                    u = max(u, simd_length(SIMD3<Double>(snapshot.u[k]) - reference.velocity([x, y, z])))
                }
            }
        }
        return (rho, u)
    }

    @Test func matchesReferenceFP32() throws {
        for collision in [Collision.srt, .trt, .regularized] {
            let difference = try differenceFromReference(.fp32, collision)
            #expect(difference.rho < 1e-5 && difference.u < 1e-5, "\(collision): \(difference)")
        }
    }

    @Test func matchesReferenceFP16S() throws {
        let difference = try differenceFromReference(.fp16s, .trt)
        #expect(difference.rho < 2e-3 && difference.u < 2e-3, "\(difference)")
    }

    /// A plug flow starting over two walls in FP32: with populations held as f - w the mass moves by rounding only
    /// (before, rounding of the equilibrium near 1/3 and 1/18 added up to 5.6e-5 in 2000 steps).
    @Test func massKeptOverWalls() throws {
        let grid = GridSize(nx: 16, ny: 18, nz: 8)
        let solver = try makeSolver(grid, .fp32, FlowSettings(tau: 0.500_01, collision: .trt))
        try solver.setCells { p in p.y == 0 || p.y == grid.ny - 1 ? (.solid, 1) : (.fluid, 0) }
        solver.initialize(field: Array(repeating: SIMD4(1, 0.05, 0, 0), count: grid.cells))
        func mass() -> Double {
            let snapshot = solver.snapshot()
            return snapshot.rho.filter { $0 > 0 }.map(Double.init).reduce(0, +)
        }
        let before = mass()
        solver.step(2000)
        #expect(abs(mass() / before - 1) < 1e-6, "mass drifts by \(mass() / before - 1)")
    }

    @Test func bytesPerCellAndBudget() throws {
        #expect(LBMSolver.bytesPerCell(.fp16s) == 40)
        #expect(LBMSolver.bytesPerCell(.fp32) == 78)
        let context = try GPUContext()
        var budget = GPUBudget(capBytes: 16 * 16 * 16 * 40)
        _ = try LBMSolver(context: context, grid: GridSize(nx: 16, ny: 16, nz: 16), storage: .fp16s,
                          settings: FlowSettings(tau: 0.8), budget: &budget)
        #expect(budget.reserved == 16 * 16 * 16 * 40)
        #expect(throws: BudgetError.self) {
            _ = try LBMSolver(context: context, grid: GridSize(nx: 2, ny: 2, nz: 2), storage: .fp16s,
                              settings: FlowSettings(tau: 0.8), budget: &budget)
        }
    }
}

@Suite(.serialized) struct BoundaryTests {
    /// Periodic in x and z, walls on the first and last y rows: bottom is body 1, top is body 2.
    private func channel(force: Double = 0, topVelocity: Double = 0, ny: Int = 18) throws -> LBMSolver {
        let solver = try makeSolver(GridSize(nx: 4, ny: ny, nz: 1), .fp32, FlowSettings(tau: 1.0, force: [force, 0, 0]))
        let motions: [UInt8: BodyMotion] = topVelocity == 0 ? [:] : [2: BodyMotion(velocity: [topVelocity, 0, 0])]
        try solver.setCells(motions: motions) { p in
            p.y == 0 ? (.solid, 1) : p.y == ny - 1 ? (.solid, 2) : (.fluid, 0)
        }
        solver.initialize()
        return solver
    }

    private func relativeL2(_ simulated: [Double], _ exact: [Double]) -> Double {
        let error = zip(simulated, exact).map { ($0 - $1) * ($0 - $1) }.reduce(0, +)
        return (error / exact.map { $0 * $0 }.reduce(0, +)).squareRoot()
    }

    @Test func poiseuilleMatchesAnalytic() throws {
        let force = 1e-6
        let solver = try channel(force: force)
        solver.step(2500)
        let snapshot = solver.snapshot()
        let nu = (1.0 - 0.5) / 3
        let exact: [Double] = (1...16).map { (y: Int) -> Double in
            let h = Double(y)
            return force / (2 * nu) * (h - 0.5) * (16.5 - h)
        }
        let simulated: [Double] = (1...16).map { Double(snapshot.u[snapshot.index(0, $0, 0)].x) }
        #expect(relativeL2(simulated, exact) < 0.01)
    }

    @Test func wallForceBalancesBodyForce() throws {
        let force = 1e-6
        let solver = try channel(force: force)
        solver.step(2500)
        let forces = solver.forces()
        let total = (forces[1]?.force.x ?? 0) + (forces[2]?.force.x ?? 0)
        #expect(abs(total / (force * 4 * 16) - 1) < 0.005, "walls take \(total)")
    }

    @Test func couetteLinear() throws {
        let wall = 0.05
        let solver = try channel(topVelocity: wall)
        solver.step(6000)
        let snapshot = solver.snapshot()
        let exact = (1...16).map { wall * (Double($0) - 0.5) / 16 }
        let simulated = (1...16).map { Double(snapshot.u[snapshot.index(0, $0, 0)].x) }
        #expect(relativeL2(simulated, exact) < 0.01)
    }

    @Test func inflowOutflowKeepsUniformFlow() throws {
        let speed = 0.05
        let grid = GridSize(nx: 48, ny: 6, nz: 6)
        let solver = try makeSolver(grid, .fp32, FlowSettings(tau: 0.8, inflow: .uniform([speed, 0, 0])))
        try solver.setCells { p in p.x == 0 ? (.inflow, 0) : p.x == grid.nx - 1 ? (.outflow, 0) : (.fluid, 0) }
        solver.initialize()
        solver.step(2000)
        let snapshot = solver.snapshot()
        let worstSpeed = snapshot.u.map { abs(Double($0.x) / speed - 1) }.max() ?? 1
        let worstDensity = snapshot.rho.map { abs(Double($0) - 1) }.max() ?? 1
        #expect(worstSpeed < 0.005 && worstDensity < 1e-3, "speed \(worstSpeed), density \(worstDensity)")
    }
}

@Suite(.serialized) struct TurbulenceTests {
    @Test func taylorGreenDecay() throws {
        let n = 64
        let tau = 0.6
        let u0 = 0.02
        let k = 2 * Double.pi / Double(n)
        let solver = try makeSolver(GridSize(nx: n, ny: n, nz: 1), .fp32, FlowSettings(tau: tau, collision: .srt))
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
        let nu = (tau - 0.5) / 3
        let expected = start * exp(-4 * nu * k * k * Double(steps))
        #expect(abs(energy() / expected - 1) < 0.02)
    }

    @Test func highReStaysFinite() throws {
        let grid = GridSize(nx: 32, ny: 32, nz: 32)
        let settings = FlowSettings(tau: 0.500_01, collision: .trt, smagorinsky: 0.17, inflow: .uniform([0.08, 0, 0]))
        let solver = try makeSolver(grid, .fp16s, settings)
        try solver.setCells { p in
            if p.x == 0 { return (.inflow, 0) }
            if p.x == grid.nx - 1 { return (.outflow, 0) }
            let inBlock = (12..<20).contains(p.x) && (12..<20).contains(p.y) && (12..<20).contains(p.z)
            return inBlock ? (.solid, 1) : (.fluid, 0)
        }
        solver.initialize()
        solver.step(2000)
        let snapshot = solver.snapshot()
        #expect(snapshot.u.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite })
        #expect((snapshot.u.map { simd_length($0) }.max() ?? 1) < 0.4)
    }
}

@Suite(.serialized) struct ForceTests {
    /// A 2D cylinder of radius 5 centred in a domain periodic in y, with uniform inflow.
    private func cylinder() throws -> LBMSolver {
        let grid = GridSize(nx: 80, ny: 41, nz: 1)
        let solver = try makeSolver(grid, .fp32, FlowSettings(tau: 0.8, inflow: .uniform([0.02, 0, 0])))
        try solver.setCells(motions: [1: BodyMotion(center: [20, 20, 0])]) { p in
            if p.x == 0 { return (.inflow, 0) }
            if p.x == grid.nx - 1 { return (.outflow, 0) }
            let d = SIMD2<Double>(Double(p.x) - 20, Double(p.y) - 20)
            return simd_length(d) <= 5 ? (.solid, 1) : (.fluid, 0)
        }
        solver.initialize()
        return solver
    }

    @Test func deterministicTwice() throws {
        let first = try cylinder()
        first.step(300)
        let second = try cylinder()
        second.step(300)
        #expect(first.forces() == second.forces())
    }

    @Test func symmetricBodyNoLift() throws {
        let solver = try cylinder()
        solver.step(4000)
        let force = try #require(solver.forces()[1]).force
        #expect(force.x > 0)
        #expect(abs(force.y) < 1e-3 * force.x, "drag \(force.x), lift \(force.y)")
    }
}
