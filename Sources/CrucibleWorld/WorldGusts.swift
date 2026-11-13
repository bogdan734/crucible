import Foundation

/// Gusts by Dryden's model as MIL-F-8785C sets it near the ground, from 10 to 1000 ft: frozen turbulence the air carries past at the
/// airspeed, its components along, across and up with σ and scale lengths L growing with height, h in ft, L_w = h,
/// L_u = L_v = h / (0.177 + 0.000823 h)^1.2, σ_w = 0.1 W₂₀ and σ_u = σ_v = σ_w / (0.177 + 0.000823 h)^0.4, W₂₀ the wind at 20 ft. The
/// along gust is the first-order filter of white noise, the others the second-order one with its zero; each is stepped exactly, its
/// state drawn first from the stationary spread, so a series has the model's spread and memory at any step.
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
        let (length, sigma) = try scales(height: height)
        var noise = WorldNoise(seed: seed)
        let decay = exp(-airspeed * step / length.x)
        var along = noise.gaussian(sigma.x)
        var across = Transverse(time: length.y / airspeed, step: step, sigma: sigma.y, noise: &noise)
        var up = Transverse(time: length.z / airspeed, step: step, sigma: sigma.z, noise: &noise)
        var gusts: [SIMD3<Double>] = []
        gusts.reserveCapacity(count)
        for _ in 0..<count {
            gusts.append(SIMD3(along, across.output, up.output))
            along = decay * along + (1 - decay * decay).squareRoot() * noise.gaussian(sigma.x)
            across.advance(&noise)
            up.advance(&noise)
        }
        return gusts
    }

    /// Dryden's transverse filter, (1 + √3 T s) / (1 + T s)² of white noise, in the companion form of its double pole −1/T: stationary
    /// spread P = diag(T³/4, T/4), output x₁ + √3 T x₂ of spread T³, scaled to σ; one step is x ← Φ x plus noise of P − Φ P Φᵀ.
    private struct Transverse {
        let time: Double, scale: Double
        let transition: (Double, Double, Double, Double)
        let draw: (Double, Double, Double)
        var state: (Double, Double)

        init(time: Double, step: Double, sigma: Double, noise: inout WorldNoise) {
            self.time = time
            scale = sigma / (time * time * time).squareRoot()
            let decay = exp(-step / time)
            let phi = (decay * (1 + step / time), decay * step, -decay * step / (time * time), decay * (1 - step / time))
            transition = phi
            let (p1, p2) = (time * time * time / 4, time / 4)
            // P − Φ P Φᵀ, then its Cholesky factor.
            let q11 = p1 - (phi.0 * phi.0 * p1 + phi.1 * phi.1 * p2)
            let q12 = -(phi.0 * phi.2 * p1 + phi.1 * phi.3 * p2)
            let q22 = p2 - (phi.2 * phi.2 * p1 + phi.3 * phi.3 * p2)
            let l11 = q11.squareRoot(), l21 = q12 / l11
            // Rounding can leave the last a hair below nought where it is nought.
            draw = (l11, l21, max(q22 - l21 * l21, 0).squareRoot())
            state = (noise.gaussian(p1.squareRoot()), noise.gaussian(p2.squareRoot()))
        }

        var output: Double { scale * (state.0 + 3.0.squareRoot() * time * state.1) }

        mutating func advance(_ noise: inout WorldNoise) {
            let (first, second) = (noise.gaussian(1), noise.gaussian(1))
            state = (
                transition.0 * state.0 + transition.1 * state.1 + draw.0 * first,
                transition.2 * state.0 + transition.3 * state.1 + draw.1 * first + draw.2 * second
            )
        }
    }
}
