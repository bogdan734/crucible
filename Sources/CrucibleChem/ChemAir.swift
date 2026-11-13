/// Dry air by mole as the U.S. Standard Atmosphere (1976) gives it: nitrogen, oxygen, argon and carbon dioxide, the rest left out.
public enum ChemAir {
    public static let parts: [(substance: ChemSubstance, share: Double)] = {
        let shares = [("N2", 0.78084), ("O2", 0.209476), ("Ar", 0.00934), ("CO2", 0.000314)]
        let total = shares.reduce(0) { $0 + $1.1 }
        return shares.map { name, share in
            guard let substance = ChemSubstances.named(name) else { preconditionFailure("air needs \(name) in the table") }
            return (substance, share / total)
        }
    }()

    /// kg/mol.
    public static let molarMass = parts.reduce(0) { $0 + $1.substance.molarMass * $1.share }

    private static let water: ChemSubstance = {
        guard let water = ChemSubstances.named("H2O") else { preconditionFailure("moist air needs H2O in the table") }
        return water
    }()

    /// Moist air by mole: the dry air's parts in the share of it that is not water, and `vapour`, the share of the molecules that are.
    public static func parts(vapour: Double) -> [(substance: ChemSubstance, share: Double)] {
        guard vapour > 0 else { return parts }
        return parts.map { ($0.substance, $0.share * (1 - vapour)) } + [(water, vapour)]
    }

    /// kg/mol of moist air with `vapour` of its molecules water.
    public static func molarMass(vapour: Double) -> Double { (1 - vapour) * molarMass + vapour * water.molarMass }

    /// The share of oxygen by mole.
    public static let oxygen: Double = {
        guard let oxygen = parts.first(where: { $0.substance.name == "O2" }) else { preconditionFailure("air without oxygen") }
        return oxygen.share
    }()
}
