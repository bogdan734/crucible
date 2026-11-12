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

    /// The share of oxygen by mole.
    public static let oxygen: Double = {
        guard let oxygen = parts.first(where: { $0.substance.name == "O2" }) else { preconditionFailure("air without oxygen") }
        return oxygen.share
    }()
}
