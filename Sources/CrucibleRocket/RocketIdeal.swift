import Foundation

/// The ideal rocket: a perfect gas of constant γ and molar mass, expanding at constant entropy from rest in the chamber to the exit,
/// one-dimensional, with no friction or heat loss (Sutton and Biblarz, Rocket Propulsion Elements, ch. 3). The real chamber and nozzle
/// are held to it.
public enum RocketIdeal {
    /// m/s², the standard gravity specific impulse is counted in.
    public static let standardGravity = 9.80665

    /// Vandenkerckhove's function of γ: √γ (2/(γ+1))^((γ+1)/(2(γ−1))).
    static func flowFunction(_ gamma: Double) -> Double {
        gamma.squareRoot() * pow(2 / (gamma + 1), (gamma + 1) / (2 * (gamma - 1)))
    }

    /// √(2γ/(γ−1) · (1 − (p_e/p_c)^((γ−1)/γ))) for the chamber over exit pressure `pressureRatio`.
    private static func expansion(_ gamma: Double, _ pressureRatio: Double) -> Double {
        (2 * gamma / (gamma - 1) * (1 - pow(1 / pressureRatio, (gamma - 1) / gamma))).squareRoot()
    }

    /// m/s: c* = √(R̃ T_c/M)/Γ, the molar mass in kg/mol.
    public static func characteristicVelocity(temperature: Double, molarMass: Double, gamma: Double) -> Double {
        (8.314462618 * temperature / molarMass).squareRoot() / flowFunction(gamma)
    }

    /// The exit's area over the throat's that expands the gas by `pressureRatio`, the chamber's pressure over the exit's.
    public static func areaRatio(gamma: Double, pressureRatio: Double) -> Double {
        flowFunction(gamma) / (pow(1 / pressureRatio, 1 / gamma) * expansion(gamma, pressureRatio))
    }

    /// The chamber's pressure over the exit's that a nozzle of `areaRatio` reaches with the flow supersonic past the throat, by
    /// bisection on its log between the critical ratio and 10⁸.
    public static func pressureRatio(gamma: Double, areaRatio: Double) -> Double {
        var (low, high) = (gamma / (gamma - 1) * log((gamma + 1) / 2), log(1e8))
        for _ in 0..<200 {
            let middle = (low + high) / 2
            if self.areaRatio(gamma: gamma, pressureRatio: exp(middle)) < areaRatio { low = middle } else { high = middle }
        }
        return exp(low)
    }

    /// Thrust over chamber pressure times throat area: the momentum the gas leaves with, and the exit's pressure against the air's
    /// (`ambientRatio`, the air's pressure over the chamber's) over the whole exit.
    public static func thrustCoefficient(gamma: Double, pressureRatio: Double, ambientRatio: Double) -> Double {
        flowFunction(gamma) * expansion(gamma, pressureRatio) + areaRatio(gamma: gamma, pressureRatio: pressureRatio) * (1 / pressureRatio - ambientRatio)
    }

    /// s: c* C_F over standard gravity.
    public static func specificImpulse(characteristicVelocity: Double, thrustCoefficient: Double) -> Double {
        characteristicVelocity * thrustCoefficient / standardGravity
    }

    /// m/s a rocket gains burning from `initialMass` down to `finalMass` with nothing pulling on it (Tsiolkovsky).
    public static func deltaV(exhaustVelocity: Double, initialMass: Double, finalMass: Double) -> Double {
        exhaustVelocity * log(initialMass / finalMass)
    }
}
