import Foundation
import simd

/// A tyre by Pacejka's Magic Formula in its 2002 form, pure slip without camber, the two directions combined by their slips each
/// taken over its own peak's: the combined slip ρ, and each force the pure one at ρ times its peak slip, in its share of ρ — so
/// the pull runs round a friction ellipse whose axes are the two peaks. The coefficients are the sedan tyre's in Chrono's data
/// (`data/vehicle/sedan/tire/Sedan_Pac02Tire.tir`, a 245/40 R18 at 4850 N, BSD-3): friction 1.174 along and 1.049 across at that
/// load, falling by 16 % and 18 % of themselves as the load doubles; both scaled by `scale`.
public struct RideTire: Sendable, Equatable {
    public var scale: Double

    public init(scale: Double) { self.scale = scale }

    /// N along and across the wheel at `load` N, the longitudinal slip `slip` and the slip angle `angle`, rad: along positive for
    /// a positive slip, across positive for a positive angle.
    public func pull(load: Double, slip: Double, angle: Double) -> SIMD2<Double> {
        guard load > 0 else { return SIMD2() }
        let (x, y) = (along(load), across(load)), sx = slip / x.peak, sy = angle / y.peak, rho = (sx * sx + sy * sy).squareRoot()
        guard rho > 1e-12 else { return SIMD2() }
        return SIMD2(sx / rho * x.force(rho * x.peak), sy / rho * y.force(rho * y.peak))
    }

    /// The longitudinal slip at which the pull along is greatest at `load` N.
    public func peakSlip(load: Double) -> Double { along(load).peak }

    /// The file's nominal load, N.
    static let nominal = 4850.0

    /// One direction's curve: D sin(C atan(B s − E (B s − atan B s))), and the slip of its peak, where C atan(…) is π/2.
    private struct Curve {
        let stiffness: Double, shape: Double, peakForce: Double, curvature: Double

        var factor: Double { stiffness / (shape * peakForce) }

        func force(_ s: Double) -> Double {
            let bs = factor * s
            return peakForce * sin(shape * atan(bs - curvature * (bs - atan(bs))))
        }

        /// u solves (1 − E) u + E atan u = tan(π / 2C), by Newton; the peak's slip is u / B.
        var peak: Double {
            let target = tan(.pi / (2 * shape))
            var u = target
            for _ in 0..<8 { u -= ((1 - curvature) * u + curvature * atan(u) - target) / ((1 - curvature) + curvature / (1 + u * u)) }
            return u / factor
        }
    }

    private func along(_ load: Double) -> Curve {
        let d = (load - Self.nominal) / Self.nominal
        return Curve(
            stiffness: load * (22.303 + 0.48896 * d) * exp(0.21253 * d), shape: 1.6411, peakForce: scale * 1.1739 * (1 - 0.16395 * d) * load,
            curvature: min(0.46403 + 0.25022 * d + 0.067842 * d * d, 0.99))
    }

    private func across(_ load: Double) -> Curve {
        let d = (load - Self.nominal) / Self.nominal
        return Curve(
            stiffness: 21.92 * Self.nominal * sin(2 * atan(load / (2.0012 * Self.nominal))), shape: 1.3507,
            peakForce: scale * 1.0489 * (1 - 0.18033 * d) * load, curvature: min(-0.0074722 - 0.0063208 * d, 0.99))
    }
}
