import CrucibleChem
import Foundation

/// How fast a flame runs into the unburnt mixture, and how much longer or shorter that makes the burn than the one fitted on petrol
/// (`docs/research/2026-11-12-fuels-note.md` §2). The laminar burning velocity at room conditions by Metghalchi and Keck's form,
/// S_L0 = B_m + B_φ (φ − φ_m)²: petrol, propane and methanol from Ansys Forte's theory guide (table 7.1, after Metghalchi et al.),
/// methane from Ansys CFX's (table 7.2); ethanol stands in by methanol's fit, both alcohols; hydrogen's is an estimate, 2.1 m/s at
/// φ = 1 and 2.9 m/s at its peak near φ = 1.8, as remembered (не проверено). The temperature and pressure exponents are the same for
/// all of them in the form, so they cancel in the ratio that sets the duration: Δθ ∝ S_L^(−2/3) (Hires, Tabaczynski and Novak,
/// SAE 780232, as remembered: не проверено).
public enum EngineFlame {
    /// B_m and B_φ in m/s, φ_m.
    private struct Fit {
        let peak: Double
        let curvature: Double
        let at: Double

        func speed(_ phi: Double) -> Double { peak + curvature * (phi - at) * (phi - at) }
    }

    private static let petrol = Fit(peak: 0.305, curvature: -0.549, at: 1.21)
    private static let propane = Fit(peak: 0.342, curvature: -1.387, at: 1.08)
    private static let methanol = Fit(peak: 0.369, curvature: -1.405, at: 1.11)
    private static let methane = Fit(peak: 0.350, curvature: -1.387, at: 1.06)
    private static let hydrogen = Fit(peak: 2.9, curvature: -1.25, at: 1.8)

    /// The fit a substance of the table burns by; nil for one that does not burn (`inert`) and for one that has none.
    private static func fit(_ substance: String) -> (fit: Fit?, inert: Bool) {
        switch substance {
        case "C8H18", "C7H16", "C7H8": (petrol, false)
        case "C3H8", "C4H10", "C2H6": (propane, false)
        case "CH3OH", "C2H5OH": (methanol, false)
        case "CH4": (methane, false)
        case "H2": (hydrogen, false)
        case "N2", "CO2", "H2O", "Ar", "He": (nil, true)
        default: (nil, false)
        }
    }

    /// m/s of `fuel` mixed with air at `phi`, at room conditions: the fits of what burns in it weighted by mass; nil when something
    /// in it has no fit.
    public static func laminarSpeed(_ fuel: ChemFuel, phi: Double) throws -> Double? {
        var (speed, burning) = (0.0, 0.0)
        for (part, share) in zip(fuel.mixture.parts, try fuel.mixture.massFractions()) where share > 0 {
            let found = fit(part.substance.name)
            if found.inert { continue }
            guard let fit = found.fit else { return nil }
            speed += share * fit.speed(phi)
            burning += share
        }
        return burning > 0 ? speed / burning : nil
    }

    /// The burn of `fuel` at `phi` that lasts `duration` on petrol at φ = 1: Δθ (S_L,petrol / S_L)^(2/3); nil when the fuel has no flame
    /// speed here. A mixture so far from its best that the fit gives it no speed does not burn.
    public static func duration(_ duration: Double, fuel: ChemFuel, phi: Double) throws -> Double? {
        guard let speed = try laminarSpeed(fuel, phi: phi) else { return nil }
        guard speed > 0 else { throw EngineError.noFlame(fuel.name, lambda: 1 / phi) }
        return duration * pow(petrol.speed(1) / speed, 2.0 / 3)
    }
}
