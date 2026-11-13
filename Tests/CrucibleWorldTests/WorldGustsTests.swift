import Foundation
import Testing
import simd

@testable import CrucibleWorld

/// Gusts by Dryden's model: the scales MIL-F-8785C sets near the ground, and series whose spread and memory are the model's.
@Suite struct WorldGustsTests {
    private let knot = 1852.0 / 3600

    @Test func nearTheGroundTheScalesGrowWithHeight() throws {
        // MIL-F-8785C from 10 to 1000 ft, h in ft: L_w = h, L_u = L_v = h / (0.177 + 0.000823 h)^1.2, σ_w = 0.1 W₂₀ and
        // σ_u = σ_v = σ_w / (0.177 + 0.000823 h)^0.4. Moderate turbulence, 30 kt at 20 ft, at 100 ft: 154 m and 2.65 m/s along.
        let gusts = WorldGusts.moderate
        #expect(abs(gusts.windAt20Feet - 30 * knot) < 1e-12 && abs(WorldGusts.light.windAt20Feet * 3 - WorldGusts.severe.windAt20Feet) < 1e-12)
        let (length, sigma) = try gusts.scales(height: 30.48)
        let base = 0.177 + 0.000823 * 100
        #expect(abs(length.x - 100 / pow(base, 1.2) * 0.3048) < 1e-9 && length.y == length.x && abs(length.z - 30.48) < 1e-12, "\(length)")
        #expect(abs(sigma.z - 3 * knot) < 1e-12 && abs(sigma.x - 3 * knot / pow(base, 0.4)) < 1e-12 && sigma.y == sigma.x, "\(sigma)")
        #expect(abs(length.x - 154.0) < 0.5 && abs(sigma.x - 2.65) < 0.01)
        // Below 10 ft and above 1000 ft this model does not hold: refused.
        #expect(throws: WorldGusts.Problem.height(2)) { try gusts.scales(height: 2) }
        #expect(throws: WorldGusts.Problem.height(400)) { try gusts.scales(height: 400) }
    }

    /// The sample correlation of `values` `lag` steps apart, over their spread.
    private func correlation(_ values: [Double], lag: Int) -> Double {
        let mean = values.reduce(0, +) / Double(values.count)
        let spread = values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)
        let together = (0..<(values.count - lag)).reduce(0.0) { $0 + (values[$1] - mean) * (values[$1 + lag] - mean) } / Double(values.count - lag)
        return together / spread
    }

    private func spread(_ values: [Double]) -> Double {
        let mean = values.reduce(0, +) / Double(values.count)
        return (values.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(values.count)).squareRoot()
    }

    @Test func theGustsHaveDrydensSpreadAndMemory() throws {
        // 400 000 steps of 5 ms at 100 m/s, 10 ft up in moderate turbulence: each component's spread is its σ within 4 %; the along gust
        // forgets as e^(−τ/T), the across and up ones as (1 − τ/2T) e^(−τ/T), T = L/V, within 0.04 at T/2, T and 2T.
        let gusts = WorldGusts.moderate, height = 3.048, airspeed = 100.0, step = 0.005
        let (length, sigma) = try gusts.scales(height: height)
        let series = try gusts.series(height: height, airspeed: airspeed, step: step, count: 400_000, seed: 3)
        for axis in 0..<3 {
            let values = series.map { $0[axis] }, time = length[axis] / airspeed
            #expect(abs(spread(values) / sigma[axis] - 1) < 0.04, "axis \(axis): \(spread(values)) against \(sigma[axis])")
            for share in [0.5, 1, 2] {
                let lag = Int((share * time / step).rounded()), tau = Double(lag) * step / time
                let expected = axis == 0 ? exp(-tau) : (1 - tau / 2) * exp(-tau)
                #expect(abs(correlation(values, lag: lag) - expected) < 0.04, "axis \(axis) at \(share) T: \(correlation(values, lag: lag)) against \(expected)")
            }
        }
        // The same seed gives the same gusts; and the first of them already has the model's spread, over 4000 seeds within 6 %.
        #expect(try gusts.series(height: height, airspeed: airspeed, step: step, count: 5, seed: 3) == Array(series.prefix(5)))
        let firsts = try (1...4000).map { try gusts.series(height: height, airspeed: airspeed, step: step, count: 1, seed: UInt64($0))[0] }
        for axis in 0..<3 {
            #expect(abs(spread(firsts.map { $0[axis] }) / sigma[axis] - 1) < 0.06, "axis \(axis): \(spread(firsts.map { $0[axis] }))")
        }
    }
}
