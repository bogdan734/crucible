import Foundation

/// Gusts by Dryden's model as MIL-F-8785C sets it near the ground, from 10 to 1000 ft: frozen turbulence the air carries past at the
/// airspeed, its components along, across and up with σ and scale lengths L growing with height, h in ft, L_w = h,
/// L_u = L_v = h / (0.177 + 0.000823 h)^1.2, σ_w = 0.1 W₂₀ and σ_u = σ_v = σ_w / (0.177 + 0.000823 h)^0.4, W₂₀ the wind at 20 ft. The
/// along gust is the first-order filter of white noise, the others the second-order one with its zero; each is stepped exactly, its
/// state drawn first from the stationary spread, so a series has the model's spread and memory at any step (`Gust`).
public struct WorldGusts: Equatable, Sendable {
    public enum Problem: Error, Equatable, Sendable {
        /// m above the ground outside the model's 10 to 1000 ft.
        case height(Double)
    }

    /// m/s at 20 ft.
    public var windAt20Feet: Double

    public init(windAt20Feet: Double) { self.windAt20Feet = windAt20Feet }

    private static let knot = 1852.0 / 3600, foot = 0.3048

    /// The specification's light, moderate and severe turbulence near the ground: 15, 30 and 45 kt at 20 ft.
    public static let light = WorldGusts(windAt20Feet: 15 * knot)
    public static let moderate = WorldGusts(windAt20Feet: 30 * knot)
    public static let severe = WorldGusts(windAt20Feet: 45 * knot)

    /// m and m/s along, across and up at `height` m above the ground.
    public func scales(height: Double) throws(Problem) -> (length: SIMD3<Double>, sigma: SIMD3<Double>) {
        let feet = height / Self.foot
        guard feet >= 10, feet <= 1000 else { throw .height(height) }
        let base = 0.177 + 0.000823 * feet
        let along = feet / pow(base, 1.2) * Self.foot, up = 0.1 * windAt20Feet
        return (SIMD3(along, along, height), SIMD3(up / pow(base, 0.4), up / pow(base, 0.4), up))
    }

    /// m/s along, across and up, `count` of them `step` s apart, at `height` m and `airspeed` m/s; the same for the same `seed`.
    public func series(height: Double, airspeed: Double, step: Double, count: Int, seed: UInt64) throws(Problem) -> [SIMD3<Double>] {
        var gust = try Gust(self, height: height, seed: seed)
        var gusts: [SIMD3<Double>] = []
        gusts.reserveCapacity(count)
        for _ in 0..<count {
            gusts.append(gust.velocity)
            try gust.advance(by: step, height: height, airspeed: airspeed)
        }
        return gusts
    }

    /// The gusts as they blow past a body. Each filter's state is kept normalised to a unit spread, so it may be stepped by the scales
    /// and airspeed of each moment and the gusts keep the model's spread and memory as height and speed change. Along: the first-order
    /// filter, x ← a x + √(1 − a²) n, a = e^(−V Δt / L). Across and up: the second-order filter with its zero, its companion form scaled by
    /// its stationary spread diag(T³/4, T/4), whose step is e^(−r) [[1 + r, r], [−r, 1 − r]], r = Δt / T, with noise of I less that times
    /// its transpose; the gust is σ (x₁ + √3 x₂) / 2.
    public struct Gust: Sendable {
        let gusts: WorldGusts
        var noise: WorldNoise
        var along: Double
        var across: SIMD2<Double>
        var up: SIMD2<Double>
        var sigma: SIMD3<Double>

        /// The gusts at `height` m, drawn from their stationary spread, the same for the same `seed`.
        public init(_ gusts: WorldGusts, height: Double, seed: UInt64) throws(Problem) {
            self.gusts = gusts
            noise = WorldNoise(seed: seed)
            sigma = try gusts.scales(height: height).sigma
            along = noise.gaussian(1)
            across = SIMD2(noise.gaussian(1), noise.gaussian(1))
            up = SIMD2(noise.gaussian(1), noise.gaussian(1))
        }

        /// m/s along, across and up.
        public var velocity: SIMD3<Double> {
            let half = 3.0.squareRoot() / 2
            return SIMD3(sigma.x * along, sigma.y * (across.x / 2 + half * across.y), sigma.z * (up.x / 2 + half * up.y))
        }

        /// The gusts `step` s on, at `height` m and `airspeed` m/s; still air carried past at no speed does not change.
        public mutating func advance(by step: Double, height: Double, airspeed: Double) throws(Problem) {
            let (length, sigma) = try gusts.scales(height: height)
            self.sigma = sigma
            let decay = exp(-airspeed * step / length.x)
            along = decay * along + (1 - decay * decay).squareRoot() * noise.gaussian(1)
            across = Self.transverse(across, ratio: airspeed * step / length.y, noise: &noise)
            up = Self.transverse(up, ratio: airspeed * step / length.z, noise: &noise)
        }

        /// The second-order filter's normalised state stepped `ratio` of its time constant.
        static func transverse(_ state: SIMD2<Double>, ratio r: Double, noise: inout WorldNoise) -> SIMD2<Double> {
            guard r > 0 else { return state }
            let decay = exp(-r), fade = decay * decay
            let next = decay * SIMD2((1 + r) * state.x + r * state.y, -r * state.x + (1 - r) * state.y)
            // I − Φ Φᵀ and its Cholesky factor; rounding can leave a nought a hair below nought when r is small.
            let q11 = 1 - fade * ((1 + r) * (1 + r) + r * r), q12 = 2 * r * r * fade, q22 = 1 - fade * (r * r + (1 - r) * (1 - r))
            let l11 = max(q11, 0).squareRoot(), l21 = l11 > 0 ? q12 / l11 : 0, l22 = max(q22 - l21 * l21, 0).squareRoot()
            let (first, second) = (noise.gaussian(1), noise.gaussian(1))
            return next + SIMD2(l11 * first, l21 * first + l22 * second)
        }
    }
}
