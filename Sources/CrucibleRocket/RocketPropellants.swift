import CrucibleChem

/// The propellants a rocket can load, each with NASA's assigned enthalpy and molar mass from CEA's `thermo.inp` (github.com/nasa/cea,
/// data/thermo.inp, read 12.11.2026). Densities as remembered from the NIST Chemistry WebBook and makers' sheets: не проверено.
public enum RocketPropellants {
    /// Finds a propellant by its name or any of its names, in any case.
    public static func named(_ name: String) -> RocketPropellant? {
        let key = name.lowercased()
        return all.first { $0.name.lowercased() == key || $0.aliases.contains { $0.lowercased() == key } }
    }

    private static func loaded(
        _ name: String, _ aliases: [String], _ formula: [ChemElement: Double], grams: Double, joules: Double, kelvin: Double, density: Double,
        reference: String
    ) -> RocketPropellant {
        RocketPropellant(
            name: name, aliases: aliases, formula: formula, molarMass: grams / 1000, molarEnthalpy: joules, temperature: kelvin, density: density,
            source: "NASA CEA thermo.inp (\(reference)): \(joules) J/mol at \(kelvin) K; density \(density) kg/m³ as remembered: не проверено")
    }

    public static let all: [RocketPropellant] = [
        loaded(
            "O2(L)", ["LOX", "liquid oxygen", "жидкий кислород", "кислород"], [.O: 2], grams: 31.9988, joules: -12_979, kelvin: 90.17,
            density: 1141, reference: "McBride 1996"),
        loaded(
            "H2(L)", ["LH2", "liquid hydrogen", "жидкий водород", "водород"], [.H: 2], grams: 2.01588, joules: -9012, kelvin: 20.27, density: 70.85,
            reference: "McBride 1996"),
        loaded(
            "RP-1", ["RP1", "kerosene", "rocket kerosene", "керосин", "ракетный керосин"], [.C: 1, .H: 1.95], grams: 13.976183, joules: -24_717.7,
            kelvin: 298.15, density: 810, reference: "Mehta et al., AIAA 95-2962"),
        loaded(
            "CH4(L)", ["LCH4", "liquid methane", "жидкий метан", "метан"], [.C: 1, .H: 4], grams: 16.04246, joules: -89_233, kelvin: 111.643,
            density: 422.6, reference: "McBride 1996"),
        loaded(
            "N2O4(L)", ["N2O4", "NTO", "dinitrogen tetroxide", "азотный тетроксид", "АТ"], [.N: 2, .O: 4], grams: 92.011, joules: -17_549,
            kelvin: 298.15, density: 1440, reference: "McBride 1996"),
        loaded(
            "CH6N2(L)", ["MMH", "monomethylhydrazine", "монометилгидразин", "ММГ"], [.C: 1, .H: 6, .N: 2], grams: 46.07174, joules: 54_200,
            kelvin: 298.15, density: 875, reference: "TRC 12/93"),
        loaded(
            "N2H4(L)", ["hydrazine", "гидразин"], [.N: 2, .H: 4], grams: 32.04516, joules: 50_380, kelvin: 298.15, density: 1004,
            reference: "Gurvich 1989"),
        loaded(
            "H2O2(L)", ["hydrogen peroxide", "перекись водорода", "пероксид водорода"], [.H: 2, .O: 2], grams: 34.01468, joules: -187_780,
            kelvin: 298.15, density: 1450, reference: "Gurvich 1989"),
        loaded(
            "C2H5OH(L)", ["ethanol", "этанол", "спирт"], [.C: 2, .H: 6, .O: 1], grams: 46.06844, joules: -277_510, kelvin: 298.15, density: 789,
            reference: "TRC 12/87"),
        loaded("H2O(L)", ["water", "вода"], [.H: 2, .O: 1], grams: 18.01528, joules: -285_830, kelvin: 298.15, density: 997, reference: "Cox 1989"),
        loaded(
            "NH4ClO4", ["AP", "ammonium perchlorate", "perchlorate", "перхлорат аммония"], [.N: 1, .H: 4, .Cl: 1, .O: 4], grams: 117.48906,
            joules: -295_767, kelvin: 298.15, density: 1950, reference: "Chase 1998"),
    ]

    /// Hydrogen peroxide of `strength`, its share by mass, the rest water: each element and the enthalpy by mass, the volumes added.
    public static func peroxide(strength: Double) throws(RocketError) -> RocketPropellant {
        guard strength > 0, strength <= 1, let pure = named("H2O2(L)"), let water = named("H2O(L)") else { throw .strength(strength) }
        var atoms: [ChemElement: Double] = [:]
        for (part, share) in [(pure, strength), (water, 1 - strength)] {
            for (element, moles) in part.atoms { atoms[element, default: 0] += share * moles }
        }
        let percent = (strength * 100).formatted(.number.precision(.fractionLength(0...1)))
        return RocketPropellant(
            name: "H2O2 \(percent) %", aliases: [], atoms: atoms, enthalpy: strength * pure.enthalpy + (1 - strength) * water.enthalpy,
            temperature: pure.temperature, density: 1 / (strength / pure.density + (1 - strength) / water.density),
            source: "H2O2(L) and H2O(L) of NASA CEA thermo.inp by mass; the density by added volumes, an estimate")
    }
}
