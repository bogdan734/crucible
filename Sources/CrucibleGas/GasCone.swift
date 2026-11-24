import Foundation

/// A cone nose-on in a supersonic stream of a perfect gas: Taylor and Maccoll's solution (1933). The flow behind the cone's shock is
/// the same along every ray from its tip, so the velocity along the ray obeys an ordinary equation in the ray's angle; it is integrated
/// from a shock at a tried angle inwards to where the gas runs along a surface, the cone that shock belongs to, and the shock's angle
/// is found by halving for the cone asked for.
extension GasDynamics {
    public struct Cone: Equatable, Sendable {
        /// The angle the shock stands at to the axis, rad.
        public let shockAngle: Double
        /// The Mach number on the cone's surface, and the pressure there over the stream's.
        public let surfaceMach: Double
        public let surfacePressure: Double
    }

    /// The flow over a cone of `halfAngle` rad at `mach`: the weak solution, as a cone in a free stream has. A cone too blunt for an
    /// attached shock at this Mach number is refused.
    public static func cone(mach: Double, halfAngle: Double, gamma: Double) throws(Problem) -> Cone {
        guard mach > 1 else { throw Problem("a shock stands only in a stream faster than sound: Mach \(text(mach))") }
        let bluntest = largestCone(mach: mach, gamma: gamma)
        guard halfAngle <= bluntest.halfAngle else {
            let degrees = (bluntest.halfAngle * 180 / .pi, halfAngle * 180 / .pi)
            throw Problem("at Mach \(text(mach)) a shock stays on a cone of \(String(format: "%.2f", degrees.0))° at most: on one of \(text(degrees.1))° it stands off")
        }
        // The cone grows with its shock's angle from the Mach wave's, where it is nothing, to the bluntest.
        let angle = root(between: asin(1 / mach), and: bluntest.shockAngle) { (cone(behind: $0, mach: mach, gamma: gamma)?.halfAngle ?? 0) < halfAngle }
        guard let found = cone(behind: angle, mach: mach, gamma: gamma) else { throw Problem("no cone stands behind a shock at \(text(angle * 180 / .pi))°") }
        return Cone(shockAngle: angle, surfaceMach: found.mach, surfacePressure: found.pressure)
    }

    /// The bluntest cone that keeps its shock at `mach`, and the angle the shock stands at then: found by narrowing on the top of
    /// the cone's angle over the shock's.
    public static func largestCone(mach: Double, gamma: Double) -> (halfAngle: Double, shockAngle: Double) {
        var (low, high) = (asin(1 / mach), Double.pi / 2)
        func size(_ angle: Double) -> Double { cone(behind: angle, mach: mach, gamma: gamma)?.halfAngle ?? 0 }
        for _ in 0..<80 {
            let (first, second) = (low + (high - low) * 0.382, low + (high - low) * 0.618)
            if size(first) < size(second) { low = first } else { high = second }
        }
        return (size((low + high) / 2), (low + high) / 2)
    }

    /// The cone behind a shock at `shockAngle`: its half angle, and the Mach number and the pressure, over the stream's, on it. The
    /// velocities are over the greatest the gas could reach; v is along the ray, w across it, towards the axis negative:
    /// v'' = (v w² − a (2v + w cot θ)) / (a − w²) with a = (γ − 1)/2 · (1 − v² − w²), integrated by Runge and Kutta's fourth-order
    /// steps until w, the velocity across the ray, is nought.
    static func cone(behind shockAngle: Double, mach: Double, gamma: Double) -> (halfAngle: Double, mach: Double, pressure: Double)? {
        let turn = deflection(mach: mach, shockAngle: shockAngle, gamma: gamma)
        guard let shock = try? normalShock(mach: max(1, mach * sin(shockAngle)), gamma: gamma), shockAngle > turn else { return nil }
        let after = shock.machAfter / sin(shockAngle - turn)
        let speed = 1 / (2 / ((gamma - 1) * after * after) + 1).squareRoot()
        var (v, w, angle) = (speed * cos(shockAngle - turn), -speed * sin(shockAngle - turn), shockAngle)
        func slopes(_ angle: Double, _ v: Double, _ w: Double) -> (Double, Double) {
            let a = (gamma - 1) / 2 * (1 - v * v - w * w)
            return (w, (v * w * w - a * (2 * v + w / tan(angle))) / (a - w * w))
        }
        let step = -shockAngle / 2000
        while angle > -step {
            let first = slopes(angle, v, w), second = slopes(angle + step / 2, v + step / 2 * first.0, w + step / 2 * first.1)
            let third = slopes(angle + step / 2, v + step / 2 * second.0, w + step / 2 * second.1), fourth = slopes(angle + step, v + step * third.0, w + step * third.1)
            let next = (v + step / 6 * (first.0 + 2 * second.0 + 2 * third.0 + fourth.0), w + step / 6 * (first.1 + 2 * second.1 + 2 * third.1 + fourth.1))
            if next.1 >= 0 {
                // The surface lies inside this step, where w passes nought.
                let part = w / (w - next.1), along = v + part * (next.0 - v)
                let surface = (2 / ((gamma - 1) * (1 / (along * along) - 1))).squareRoot()
                let pressure = shock.pressure * stagnation(mach: after, gamma: gamma).pressure / stagnation(mach: surface, gamma: gamma).pressure
                return (angle + part * step, surface, pressure)
            }
            (v, w, angle) = (next.0, next.1, angle + step)
        }
        return nil
    }
}
