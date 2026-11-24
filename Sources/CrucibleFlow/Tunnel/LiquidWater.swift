import Foundation

/// Liquid water at 0.1 MPa by IAPWS's release SR6-08 (2011, "Revised Supplementary Release on Properties of Liquid Water at 0.1 MPa"):
/// the volume and the heat capacity from its Gibbs energy, the viscosity and the conductivity by its sums of powers of T / 300 K.
/// It holds from 253.15 to 383.15 K, the liquid supercooled and superheated at the ends; the coefficients as the `iapws` package
/// (J. J. Gómez Romera) carries them, read 24.11.2026.
enum LiquidWater {
    /// J/(kg K).
    private static let gasConstant = 461.51805
    private static let pressure = 1e5
    /// The release's reducing temperature, K.
    private static let reducing = 10.0

    /// kg/m³.
    static func density(at kelvin: Double) -> Double {
        let (alpha, beta) = variables(kelvin)
        let alphas = zip([6.74458446e3, -2.22521604e5, 1.00231247e8, -1.63552118e9, 8.32299658e9], [4.0, 5, 7, 8, 9])
        let betas = zip([5.78545292e-3, -1.53195665e-2, 3.11337859e-2, -4.23546241e-2, 3.38713507e-2, -1.19946761e-2], [1.0, 2, 3, 4, 5, 6])
        let sum = 1.93763157e-2 + alphas.reduce(0) { $0 + $1.0 * pow(alpha, $1.1) } + betas.reduce(0) { $0 + $1.0 * pow(beta, $1.1) }
        return pressure / (gasConstant * reducing * sum)
    }

    /// J/(kg K) at constant pressure.
    static func heatCapacity(at kelvin: Double) -> Double {
        let (alpha, beta) = variables(kelvin)
        let alphas = zip([-1.661470539e5, 2.708781640e6, -1.557191544e8], [4.0, 5, 7])
        let betas = zip([-8.237426256e-1, 1.908956353, -2.017597384, 8.546361348e-1], [2.0, 3, 4, 5])
        let bent = alphas.reduce(0) { $0 + $1.1 * ($1.1 + 1) * $1.0 * pow(alpha, $1.1 + 2) } + betas.reduce(0) { $0 + $1.1 * ($1.1 + 1) * $1.0 * pow(beta, $1.1 + 2) }
        return -gasConstant * (-8.983025854 + kelvin / reducing * bent)
    }

    /// Pa s.
    static func viscosity(at kelvin: Double) -> Double {
        1e-6 * zip([280.68, 511.45, 61.131, 0.45903], [-1.9, -7.7, -19.6, -40]).reduce(0) { $0 + $1.0 * pow(kelvin / 300, $1.1) }
    }

    /// W/(m K).
    static func conductivity(at kelvin: Double) -> Double {
        zip([1.6630, -1.7781, 1.1567, -0.432115], [-1.15, -3.4, -6.0, -7.6]).reduce(0) { $0 + $1.0 * pow(kelvin / 300, $1.1) }
    }

    /// The release's two variables: the distances to 593 K above and 232 K below, turned over.
    private static func variables(_ kelvin: Double) -> (alpha: Double, beta: Double) { (reducing / (593 - kelvin), reducing / (kelvin - 232)) }
}
