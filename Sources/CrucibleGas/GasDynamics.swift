import Foundation

/// A perfect gas with a constant ratio of heats `gamma` in steady flow: what its Mach number says of its state, its stream tube, its
/// shocks and its fans (NACA Report 1135, "Equations, Tables, and Charts for Compressible Flow", 1953). Angles are in radians.
public enum GasDynamics {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// What a shock does to the gas that passes it: the Mach number behind it, and the pressure, density, temperature and total
    /// pressure behind over those ahead.
    public struct Jump: Equatable, Sendable {
        public let machAfter: Double
        public let pressure: Double
        public let density: Double
        public let temperature: Double
        public let totalPressure: Double
    }

    /// The gas brought to rest without loss, over the gas as it flows at `mach`: T0/T, p0/p and ρ0/ρ.
    public static func stagnation(mach: Double, gamma: Double) -> (temperature: Double, pressure: Double, density: Double) {
        let temperature = 1 + (gamma - 1) / 2 * mach * mach
        return (temperature, pow(temperature, gamma / (gamma - 1)), pow(temperature, 1 / (gamma - 1)))
    }

    /// The stream tube's area at `mach` over its area at the throat, where the gas is at Mach 1.
    public static func areaRatio(mach: Double, gamma: Double) -> Double {
        pow(2 / (gamma + 1) * stagnation(mach: mach, gamma: gamma).temperature, (gamma + 1) / (2 * (gamma - 1))) / mach
    }

    /// The Mach number where the stream tube is `areaRatio` times its throat: before the throat, or beyond it when `supersonic`.
    public static func mach(areaRatio: Double, gamma: Double, supersonic: Bool) throws(Problem) -> Double {
        guard areaRatio >= 1 else { throw Problem("a stream tube is nowhere narrower than its throat: the area ratio \(text(areaRatio)) is under 1") }
        // The area falls to the throat and grows beyond it.
        return root(between: supersonic ? 1 : 0, and: supersonic ? 1 + 10 * areaRatio : 1) { (Self.areaRatio(mach: $0, gamma: gamma) < areaRatio) == supersonic }
    }

    /// A shock square to a stream at `mach`.
    public static func normalShock(mach: Double, gamma: Double) throws(Problem) -> Jump {
        guard mach >= 1 else { throw Problem("a shock stands only in a stream faster than sound: Mach \(text(mach))") }
        let square = mach * mach
        let pressure = 1 + 2 * gamma / (gamma + 1) * (square - 1), density = (gamma + 1) * square / ((gamma - 1) * square + 2)
        let after = (((gamma - 1) * square + 2) / (2 * gamma * square - (gamma - 1))).squareRoot()
        let total = pressure * stagnation(mach: after, gamma: gamma).pressure / stagnation(mach: mach, gamma: gamma).pressure
        return Jump(machAfter: after, pressure: pressure, density: density, temperature: pressure / density, totalPressure: total)
    }

    /// The angle a shock standing at `shockAngle` to a stream at `mach` turns it through: the θ-β-M relation.
    public static func deflection(mach: Double, shockAngle: Double, gamma: Double) -> Double {
        let normal = mach * sin(shockAngle)
        return atan(2 / tan(shockAngle) * (normal * normal - 1) / (mach * mach * (gamma + cos(2 * shockAngle)) + 2))
    }

    /// The largest turn a shock attached to a body gives a stream at `mach`, and the angle the shock stands at then (the report's eq. 168).
    public static func largestDeflection(mach: Double, gamma: Double) -> (deflection: Double, shockAngle: Double) {
        let square = mach * mach
        let sine = ((gamma + 1) * square - 4 + ((gamma + 1) * ((gamma + 1) * square * square + 8 * (gamma - 1) * square + 16)).squareRoot()) / (4 * gamma * square)
        let angle = asin(sine.squareRoot())
        return (deflection(mach: mach, shockAngle: angle, gamma: gamma), angle)
    }

    /// The shock a wedge that turns a stream at `mach` through `deflection` makes: the angle it stands at and what it does to the gas;
    /// the weak one of the two the relation allows, as a wedge in a free stream has, or the strong one. A turn past the largest has no
    /// attached shock.
    public static func obliqueShock(mach: Double, deflection: Double, gamma: Double, strong: Bool = false) throws(Problem) -> (angle: Double, jump: Jump) {
        guard mach >= 1 else { throw Problem("a shock stands only in a stream faster than sound: Mach \(text(mach))") }
        let largest = largestDeflection(mach: mach, gamma: gamma)
        guard deflection <= largest.deflection else {
            let degrees = (largest.deflection * 180 / .pi, deflection * 180 / .pi)
            throw Problem("at Mach \(text(mach)) a shock turns the stream \(String(format: "%.2f", degrees.0))° at most: at \(text(degrees.1))° it stands off the body")
        }
        // The turn grows with the shock's angle from the Mach wave to the largest, and falls from there to the normal shock.
        let angle = root(between: strong ? largest.shockAngle : asin(1 / mach), and: strong ? .pi / 2 : largest.shockAngle) {
            (Self.deflection(mach: mach, shockAngle: $0, gamma: gamma) < deflection) != strong
        }
        let normal = try normalShock(mach: max(1, mach * sin(angle)), gamma: gamma)
        let jump = Jump(
            machAfter: normal.machAfter / sin(angle - deflection), pressure: normal.pressure, density: normal.density, temperature: normal.temperature,
            totalPressure: normal.totalPressure)
        return (angle, jump)
    }

    /// The angle a stream has turned through in speeding from Mach 1 to `mach` round a corner: the Prandtl–Meyer function.
    public static func prandtlMeyer(mach: Double, gamma: Double) -> Double {
        let ratio = ((gamma + 1) / (gamma - 1)).squareRoot(), beyond = (mach * mach - 1).squareRoot()
        return ratio * atan(beyond / ratio) - atan(beyond)
    }

    /// The Mach number of a stream that has turned through `angle` from Mach 1.
    public static func mach(prandtlMeyer angle: Double, gamma: Double) throws(Problem) -> Double {
        let most = .pi / 2 * (((gamma + 1) / (gamma - 1)).squareRoot() - 1)
        guard angle < most else {
            throw Problem("the gas turns \(String(format: "%.2f", most * 180 / .pi))° at most in a fan: \(text(angle * 180 / .pi))° is past the vacuum")
        }
        var high = 2.0
        while prandtlMeyer(mach: high, gamma: gamma) < angle { high *= 2 }
        return root(between: 1, and: high) { prandtlMeyer(mach: $0, gamma: gamma) < angle }
    }

    /// The point between `low` and `high` where `below` turns from true to false, by halving 64 times: as close as the numbers go.
    public static func root(between low: Double, and high: Double, below: (Double) -> Bool) -> Double {
        var (low, high) = (low, high)
        for _ in 0..<64 {
            let middle = (low + high) / 2
            if below(middle) { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }

    static func text(_ value: Double) -> String { String(format: "%g", value) }
}
