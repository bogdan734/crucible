/// A substance going into a flame: how many moles, how warm, and whether as a liquid.
public struct ChemReactant: Equatable, Sendable {
    public var substance: ChemSubstance
    public var moles: Double
    /// K; a liquid only at 298.15.
    public var temperature: Double
    public var liquid: Bool

    public init(substance: ChemSubstance, moles: Double, temperature: Double = 298.15, liquid: Bool = false) {
        self.substance = substance
        self.moles = moles
        self.temperature = temperature
        self.liquid = liquid
    }
}

/// The species a flame of carbon, hydrogen, oxygen and nitrogen in air burns to, the dissociated ones with them.
public enum ChemProducts {
    public static let combustion: [ChemSubstance] = ["CO2", "H2O", "N2", "O2", "CO", "H2", "OH", "H", "O", "NO", "N", "Ar"].map { name in
        guard let found = ChemSubstances.named(name) else { preconditionFailure("the table lacks \(name)") }
        return found
    }
}
