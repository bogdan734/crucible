import Foundation
import simd

/// The S7 check of the wall model on a turbulent channel.
enum WallCases {
    /// Plane channel at Re_tau 2000, 32 cells from each wall to the centre line, periodic over 2π by π half-heights
    /// and driven by a body force, which fixes u_tau. With the wall model the first cell sits at y+ ≈ 31. The bulk
    /// velocity must match Dean's correlation and the mean profile the log law between y+ 100 and 600.
    static let channel = ValidationCase(name: "channel Re_tau 2000 (Dean 1978)") { context in
        let reference = try context.reference("dean1978.json")
        guard let coefficient = reference["coefficient"] as? Double, let exponent = reference["exponent"] as? Double,
            let logLaw = reference["logLaw"] as? [String: Double], let kappa = logLaw["kappa"], let b = logLaw["B"]
        else { throw LBMError.gpu("dean1978.json lacks the correlation or the log law") }
        let reTau = 2000.0
        let delta = 32
        // Dean: 2 / U_b+² = coefficient (2 Re_tau U_b+)^exponent.
        let deanBulk = bisect(1, 60) { 2 / ($0 * $0) - coefficient * pow(2 * reTau * $0, exponent) }
        let bulkTarget = 0.06
        let utau = bulkTarget / deanBulk
        let nu = utau * Double(delta) / reTau
        let grid = GridSize(nx: 201, ny: 101, nz: 2 * delta + 2)
        // FP32: the push of the force in one step is far below what FP16S can hold.
        let settings = FlowSettings(
            tau: 3 * nu + 0.5, collision: .regularized, smagorinsky: 0.17, force: [utau * utau / Double(delta), 0, 0],
            wallModel: true)
        let solver = try context.solver(grid, .fp32, settings)
        try solver.setCells { p in p.z == 0 ? (.solid, 1) : p.z == grid.nz - 1 ? (.solid, 2) : (.fluid, 0) }
        solver.initialize(field: channelStart(grid, delta: delta, utau: utau, nu: nu, bulk: bulkTarget))

        let turnover = Double(delta) / utau
        let transient = Int(15 * turnover)
        let window = Int(15 * turnover)
        solver.step(transient)
        var profile = [Double](repeating: 0, count: delta)
        var samples = 0
        while solver.timeStep < transient + window {
            solver.step(Int(turnover / 2))
            let field = solver.snapshot()
            var rows = [Double](repeating: 0, count: delta)
            for z in 1...(2 * delta) {
                var sum = 0.0
                for y in 0..<grid.ny {
                    for x in 0..<grid.nx { sum += Double(field.u[field.index(x, y, z)].x) }
                }
                rows[min(z - 1, 2 * delta - z)] += sum / Double(2 * grid.nx * grid.ny)
            }
            let bulk = rows.reduce(0, +) / Double(delta)
            guard bulk.isFinite, bulk < 0.2 else { throw LBMError.gpu("the channel ran away: bulk velocity \(bulk)") }
            for k in 0..<delta { profile[k] += rows[k] }
            samples += 1
        }
        profile = profile.map { $0 / Double(samples) }
        let bulkPlus = profile.reduce(0, +) / Double(delta) / utau
        var worst = 0.0
        for k in 0..<delta {
            let yPlus = (Double(k) + 0.5) * utau / nu
            guard (100...600).contains(yPlus) else { continue }
            let logPlus = log(yPlus) / kappa + b
            worst = max(worst, abs(profile[k] / utau / logPlus - 1))
        }
        return [
            ValidationResult("U_b+", value: bulkPlus, reference: deanBulk, rule: .relative(0.05)),
            ValidationResult("log layer, worst u+ error", value: worst, reference: 0, rule: .absolute(0.07)),
        ]
    }

    /// Spalding's mean profile with large rolls and streaks on top, zero at the walls, to set off turbulence.
    static func channelStart(_ grid: GridSize, delta: Int, utau: Double, nu: Double, bulk: Double) -> [SIMD4<Float>] {
        var field: [SIMD4<Float>] = []
        field.reserveCapacity(grid.cells)
        for z in 0..<grid.nz {
            for y in 0..<grid.ny {
                for x in 0..<grid.nx {
                    guard z > 0, z < grid.nz - 1 else {
                        field.append(SIMD4(1, 0, 0, 0))
                        continue
                    }
                    let wall = min(Double(z) - 0.5, Double(grid.nz) - 1.5 - Double(z))
                    let mean = utau * spaldingUPlus(yPlus: wall * utau / nu)
                    let (sx, sy) = (2 * Double.pi * Double(x) / Double(grid.nx), 2 * Double.pi * Double(y) / Double(grid.ny))
                    let envelope = sin(Double.pi * (Double(z) - 0.5) / Double(2 * delta))
                    let u = mean + 0.1 * bulk * envelope * sin(4 * sy) * cos(sx)
                    let v = 0.05 * bulk * envelope * sin(3 * sx)
                    let w = 0.05 * bulk * envelope * sin(2 * sx + sy) * cos(3 * sy)
                    field.append(SIMD4(1, Float(u), Float(v), Float(w)))
                }
            }
        }
        return field
    }

    /// u+ at a given y+ by Spalding's law (κ 0.41, B 5.2), the same as the wall model's.
    private static func spaldingUPlus(yPlus: Double) -> Double {
        bisect(0, 60) { up in
            let x = 0.41 * up
            return yPlus - (up + exp(-0.41 * 5.2) * (exp(x) - 1 - x - x * x / 2 - x * x * x / 6))
        }
    }

    /// Root of a function that is positive at `low` and negative at `high`.
    private static func bisect(_ low: Double, _ high: Double, _ f: (Double) -> Double) -> Double {
        var (low, high) = (low, high)
        for _ in 0..<100 {
            let middle = (low + high) / 2
            if f(middle) > 0 { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }
}
