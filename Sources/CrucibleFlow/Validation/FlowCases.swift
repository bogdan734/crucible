import Foundation
import simd

/// The S1 checks of the flow solver against analytic solutions and published benchmarks.
enum FlowCases {
    /// Million lattice updates per second on a cube with the production settings: FP16S, TRT, LES.
    static func throughput(size: Int) -> ValidationCase {
        ValidationCase(name: "throughput \(size)³") { context in
            let grid = GridSize(nx: size, ny: size, nz: size)
            let settings = FlowSettings(tau: 0.5001, collision: .trt, smagorinsky: 0.17, inflow: .uniform([0.05, 0, 0]))
            let solver = try context.solver(grid, .fp16s, settings)
            try solver.setCells { p in p.x == 0 ? (.inflow, 0) : p.x == size - 1 ? (.outflow, 0) : (.fluid, 0) }
            solver.initialize()
            solver.step(50)
            let warm = (steps: solver.timeStep, seconds: solver.gpuSeconds)
            solver.step(size >= 256 ? 600 : 2000)
            let updates = Double(grid.cells) * Double(solver.timeStep - warm.steps)
            let mlups = updates / (solver.gpuSeconds - warm.seconds) / 1e6
            return [ValidationResult("MLUPs/s", value: mlups, reference: size >= 256 ? 2500 : 0, rule: .atLeast)]
        }
    }

    /// Body-force driven channel, 32 cells wide; the profile must be the parabola.
    static let poiseuille = ValidationCase(name: "Poiseuille") { context in
        let force = 1e-6
        let tau = 0.8
        let solver = try channel(context, tau: tau, force: force, topVelocity: 0)
        solver.step(50_000)
        let snapshot = solver.snapshot()
        let nu = (tau - 0.5) / 3
        let exact = (1...32).map { (y: Int) -> Double in force / (2 * nu) * (Double(y) - 0.5) * (32.5 - Double(y)) }
        let simulated = (1...32).map { Double(snapshot.u[snapshot.index(0, $0, 0)].x) }
        return [ValidationResult("L2 error", value: relativeL2(simulated, exact), reference: 0, rule: .absolute(0.01))]
    }

    /// Shear between a resting and a moving wall; the profile must be linear.
    static let couette = ValidationCase(name: "Couette") { context in
        let wall = 0.05
        let solver = try channel(context, tau: 0.8, force: 0, topVelocity: wall)
        solver.step(50_000)
        let snapshot = solver.snapshot()
        let exact = (1...32).map { wall * (Double($0) - 0.5) / 32 }
        let simulated = (1...32).map { Double(snapshot.u[snapshot.index(0, $0, 0)].x) }
        return [ValidationResult("L2 error", value: relativeL2(simulated, exact), reference: 0, rule: .absolute(0.01))]
    }

    private static func channel(_ context: ValidationContext, tau: Double, force: Double, topVelocity: Double) throws -> LBMSolver {
        let ny = 34
        let solver = try context.solver(GridSize(nx: 4, ny: ny, nz: 1), .fp32, FlowSettings(tau: tau, force: [force, 0, 0]))
        let motions: [UInt8: BodyMotion] = topVelocity == 0 ? [:] : [2: BodyMotion(velocity: [topVelocity, 0, 0])]
        try solver.setCells(motions: motions) { p in p.y == 0 ? (.solid, 1) : p.y == ny - 1 ? (.solid, 2) : (.fluid, 0) }
        solver.initialize()
        return solver
    }

    /// Ghia et al. 1982, u along the vertical centre line of a 128 × 128 cavity at Re 100.
    static let cavityRe100 = ValidationCase(name: "cavity Re 100 (Ghia)") { context in
        let reference = try context.reference("ghia1982_cavity_re100.json")
        guard let stations = reference["y"] as? [Double], let values = reference["u"] as? [Double] else {
            throw LBMError.gpu("ghia1982_cavity_re100.json has no y and u")
        }
        let n = 128
        let lid = 0.1
        let tau = 3 * lid * Double(n) / 100 + 0.5
        let solver = try context.solver(GridSize(nx: n + 2, ny: n + 2, nz: 1), .fp32, FlowSettings(tau: tau))
        try solver.setCells(motions: [2: BodyMotion(velocity: [lid, 0, 0])]) { p in
            if p.x == 0 || p.x == n + 1 || p.y == 0 { return (.solid, 1) }
            return p.y == n + 1 ? (.solid, 2) : (.fluid, 0)
        }
        solver.initialize()
        func centreLine() -> [Double] {
            let snapshot = solver.snapshot()
            return (0...(n + 1)).map { y in
                0.5 * Double(snapshot.u[snapshot.index(n / 2, y, 0)].x + snapshot.u[snapshot.index(n / 2 + 1, y, 0)].x) / lid
            }
        }
        var profile = centreLine()
        for _ in 0..<40 {
            solver.step(2000)
            let next = centreLine()
            let change = zip(next, profile).map { abs($0 - $1) }.max() ?? 0
            profile = next
            if change < 1e-6 { break }
        }
        var worst = 0.0
        for (y, expected) in zip(stations, values) where y > 0 && y < 1 {
            let row = y * Double(n) + 0.5
            let below = Int(row)
            let t = row - Double(below)
            worst = max(worst, abs((1 - t) * profile[below] + t * profile[below + 1] - expected))
        }
        return [ValidationResult("max |u - Ghia| / U", value: worst, reference: 0, rule: .absolute(0.02))]
    }

    /// DFG 2D-1 (Schäfer & Turek 1996): steady flow around a cylinder of 20 cells at Re 20.
    static let cylinderRe20 = ValidationCase(name: "cylinder Re 20 (DFG 2D-1)") { context in
        let reference = try context.reference("schaefer_turek_1996.json")
        guard let re20 = reference["re20"] as? [String: Double], let cd = re20["cd"], let cl = re20["cl"],
            let dp = re20["pressureDifference"]
        else { throw LBMError.gpu("schaefer_turek_1996.json has no re20 block") }

        let channel = try dfgChannel(context, diameter: 20, reynolds: 20)
        channel.solver.step(Int(4 * Double(channel.solver.grid.nx) / channel.meanVelocity))
        var drag = channel.coefficients().cd
        for _ in 0..<40 {
            channel.solver.step(2000)
            let next = channel.coefficients().cd
            if abs(next - drag) < 1e-6 * abs(next) { break }
            drag = next
        }
        let coefficients = channel.coefficients()
        return [
            ValidationResult("cD", value: coefficients.cd, reference: cd, rule: .relative(0.05)),
            ValidationResult("cL", value: coefficients.cl, reference: cl, rule: .absolute(0.02)),
            ValidationResult("pressure difference", value: channel.pressureDifference(), reference: dp, rule: .relative(0.05)),
        ]
    }

    /// DFG 2D-2: vortex shedding at Re 100, cylinder of 32 cells; Strouhal number from the lift signal.
    static let cylinderRe100 = ValidationCase(name: "cylinder Re 100 (DFG 2D-2)") { context in
        let reference = try context.reference("schaefer_turek_1996.json")
        guard let re100 = reference["re100"] as? [String: Any], let cdMax = re100["cdMax"] as? Double,
            let clMax = re100["clMax"] as? Double, let strouhal = re100["strouhal"] as? Double
        else { throw LBMError.gpu("schaefer_turek_1996.json has no re100 block") }

        let channel = try dfgChannel(context, diameter: 32, reynolds: 100)
        channel.solver.step(Int(6 * Double(channel.solver.grid.nx) / channel.meanVelocity))
        var drag: [Double] = []
        var lift: [Double] = []
        let every = 10
        let fourPeriods = Int(4 * channel.diameter / (0.3 * channel.meanVelocity))
        for _ in 0..<(fourPeriods / every) {
            channel.solver.step(every)
            let c = channel.coefficients()
            drag.append(c.cd)
            lift.append(c.cl)
        }
        var crossings: [Double] = []
        for k in 1..<lift.count where lift[k - 1] < 0 && lift[k] >= 0 {
            crossings.append(Double(k - 1) + lift[k - 1] / (lift[k - 1] - lift[k]))
        }
        let period = crossings.count > 1 ? (crossings.last! - crossings.first!) / Double(crossings.count - 1) * Double(every) : .nan
        let measured = channel.diameter / (period * channel.meanVelocity)
        return [
            ValidationResult("Strouhal", value: measured, reference: strouhal, rule: .relative(0.05)),
            ValidationResult("max cD", value: drag.max() ?? .nan, reference: cdMax, rule: .relative(0.05)),
            ValidationResult("max cL", value: lift.max() ?? .nan, reference: clMax, rule: .relative(0.10)),
        ]
    }

    /// The DFG channel scaled so the cylinder is `diameter` cells.
    private struct DFGChannel {
        let solver: LBMSolver
        let diameter: Double
        let meanVelocity: Double
        let probes: (front: Int, rear: Int)

        func coefficients() -> (cd: Double, cl: Double) {
            let force = solver.forces()[2]?.force ?? .zero
            let scale = 2 / (meanVelocity * meanVelocity * diameter)
            return (force.x * scale, force.y * scale)
        }

        /// p(0.15, 0.2) - p(0.25, 0.2) in the benchmark's units (mean velocity 0.2, density 1).
        func pressureDifference() -> Double {
            let snapshot = solver.snapshot()
            let latticeDifference = Double(snapshot.rho[probes.front] - snapshot.rho[probes.rear]) / 3
            let scale = 0.2 / meanVelocity
            return latticeDifference * scale * scale
        }
    }

    /// Mean inflow 0.02 in lattice units: the benchmark is incompressible and drag grows with the lattice Mach number
    /// (max cD at Re 100 is 3.44 at 0.05, 3.34 at 0.03, 3.30 at 0.02).
    private static func dfgChannel(_ context: ValidationContext, diameter d: Int, reynolds: Double) throws -> DFGChannel {
        let meanVelocity = 0.02
        let cellsPerMetre = Double(d) / 0.1
        let fluidRows = Int((0.41 * cellsPerMetre).rounded())
        let ny = fluidRows + 2
        let nx = Int((2.2 * cellsPerMetre).rounded())
        let centre = SIMD2<Double>(0.2 * cellsPerMetre, 0.2 * cellsPerMetre + 0.5)
        let radius = Double(d) / 2
        let tau = 3 * meanVelocity * Double(d) / reynolds + 0.5
        let settings = FlowSettings(tau: tau, collision: .trt, inflow: .parabolicX(peak: 1.5 * meanVelocity))
        let solver = try context.solver(GridSize(nx: nx, ny: ny, nz: 1), .fp32, settings)
        let walls = { (p: SIMD3<Double>) -> Double in
            min(simd_length(SIMD2(p.x, p.y) - centre) - radius, p.y - 0.5, Double(ny) - 1.5 - p.y)
        }
        try solver.setCells(motions: [2: BodyMotion(center: SIMD3(centre, 0))], distance: walls) { p in
            if p.y == 0 || p.y == ny - 1 { return (.solid, 0) }
            if simd_length(SIMD2<Double>(Double(p.x), Double(p.y)) - centre) <= radius { return (.solid, 2) }
            return p.x == 0 ? (.inflow, 0) : p.x == nx - 1 ? (.outflow, 0) : (.fluid, 0)
        }
        solver.initialize()
        let row = Int(centre.y.rounded())
        let front = Int((0.15 * cellsPerMetre).rounded()) + nx * row
        let rear = Int((0.25 * cellsPerMetre).rounded()) + nx * row
        return DFGChannel(solver: solver, diameter: Double(d), meanVelocity: meanVelocity, probes: (front, rear))
    }

    /// Sphere of 16 cells, inlet 6 diameters upstream, box 8 diameters wide and periodic sideways; drag against the
    /// standard drag curve. At Re 200 the boundary layer is about one cell thick, so that case waits for S7.
    static func sphere(reynolds: Double) -> ValidationCase {
        ValidationCase(name: "sphere Re \(Int(reynolds)) (standard drag curve)") { context in
            let reference = try context.reference("sphere_drag.json")
            guard reference["clift"] != nil else { throw LBMError.gpu("sphere_drag.json has no clift block") }
            let d = 16.0
            let speed = 0.03
            let grid = GridSize(nx: 18 * 16, ny: 128, nz: 128)
            let collision: Collision = reynolds > 100 ? .srt : .trt
            let settings = FlowSettings(tau: 3 * speed * d / reynolds + 0.5, collision: collision, inflow: .uniform([speed, 0, 0]))
            let solver = try context.solver(grid, .fp32, settings)
            let centre = SIMD3<Double>(6 * d, 63.5, 63.5)
            let wall = { (p: SIMD3<Double>) in simd_length(p - centre) - d / 2 }
            try solver.setCells(motions: [1: BodyMotion(center: centre)], distance: wall) { p in
                if p.x == 0 { return (.inflow, 0) }
                if p.x == grid.nx - 1 { return (.outflow, 0) }
                return simd_length(SIMD3<Double>(p) - centre) <= d / 2 ? (.solid, 1) : (.fluid, 0)
            }
            solver.initialize()
            solver.step(Int(3 * Double(grid.nx) / speed))
            let samples = 100
            var drag = 0.0
            for _ in 0..<samples {
                solver.step(20)
                drag += solver.forces()[1]?.force.x ?? .nan
            }
            let cd = drag / Double(samples) / (0.5 * speed * speed * Double.pi * d * d / 4)
            let expected = 24 / reynolds * (1 + 0.1935 * pow(reynolds, 0.6305))
            return [ValidationResult("cD", value: cd, reference: expected, rule: .relative(0.08))]
        }
    }

    /// Decay of the kinetic energy of a 64 × 64 Taylor–Green vortex against the analytic exponent.
    static let taylorGreen = ValidationCase(name: "Taylor-Green") { context in
        _ = try context.reference("taylor_green.json")
        let n = 64
        let tau = 0.6
        let u0 = 0.02
        let k = 2 * Double.pi / Double(n)
        let solver = try context.solver(GridSize(nx: n, ny: n, nz: 1), .fp32, FlowSettings(tau: tau, collision: .srt))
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
        let steps = 2000
        solver.step(steps)
        let expected = start * exp(-4 * (tau - 0.5) / 3 * k * k * Double(steps))
        return [ValidationResult("energy / analytic", value: energy() / expected, reference: 1, rule: .relative(0.02))]
    }

    private static func relativeL2(_ simulated: [Double], _ exact: [Double]) -> Double {
        let error = zip(simulated, exact).map { ($0 - $1) * ($0 - $1) }.reduce(0, +)
        return (error / exact.map { $0 * $0 }.reduce(0, +)).squareRoot()
    }
}
