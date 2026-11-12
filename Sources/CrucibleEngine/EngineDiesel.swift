import Foundation

/// How a compression-ignition engine lights its fuel (`docs/research/2026-11-12-fuels-note.md` §2): the delay from the start of
/// injection to ignition by Hardenberg and Hase (SAE 790493; Heywood eq. 10.37), and the share of the fuel that has mixed in that time
/// and burns at once by Watson, Pilley and Marzouk (SAE 800029). The constants as remembered, не проверено.
public enum EngineDiesel {
    /// rad of crank from the start of injection to ignition at `pressure` Pa and `temperature` K of the charge, for a fuel of
    /// `cetane` at `meanPistonSpeed` m/s: (0.36 + 0.22 S̄_p) exp[E_A (1/(R T) − 1/17190) (21.2 / (p − 12.4))^0.63] degrees, E_A =
    /// 618840 / (CN + 25) J/mol, p in bar. Infinite where the correlation has no meaning, at 12.4 bar or less.
    public static func delay(cetane: Double, pressure: Double, temperature: Double, meanPistonSpeed: Double) -> Double {
        let bar = pressure / 1e5
        guard bar > 12.4 else { return .infinity }
        let activation = 618_840 / (cetane + 25)
        let degrees = (0.36 + 0.22 * meanPistonSpeed) * exp(activation * (1 / (8.3143 * temperature) - 1.0 / 17190) * pow(21.2 / (bar - 12.4), 0.63))
        return degrees * .pi / 180
    }

    /// The share of the fuel that burns at once after a delay of `delay` s at the equivalence ratio `phi`: 1 − 0.926 φ^0.37 / τ^0.26,
    /// τ in ms, and none when that is below 0.
    public static func premixedShare(phi: Double, delay: Double) -> Double {
        min(1, max(0, 1 - 0.926 * pow(phi, 0.37) / pow(delay * 1000, 0.26)))
    }

    /// rad the share burnt at once takes, as remembered: не проверено.
    static let premixedDuration = 6 * Double.pi / 180

    /// Past this angle after the top the fuel lights too late to count: a misfire, rad.
    static let latestIgnition = 60 * Double.pi / 180
}
