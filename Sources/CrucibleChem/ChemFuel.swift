/// A fuel: a mixture of substances, burnt as a liquid or a gas, with the ratings that are measured on it. Everything else (the air
/// it needs, the heat it holds, the CO₂ it makes) follows from its atoms and their heats of formation, so it cannot disagree with them.
public struct ChemFuel: Equatable, Sendable {
    public enum State: String, CaseIterable, Sendable { case liquid, gas }

    /// What engines measure on a fuel: typed with their source, never computed from a composition.
    public struct Ratings: Equatable, Sendable {
        public var ron: Double?
        public var mon: Double?
        public var cetane: Double?
        public var methane: Double?

        public init(ron: Double? = nil, mon: Double? = nil, cetane: Double? = nil, methane: Double? = nil) {
            self.ron = ron
            self.mon = mon
            self.cetane = cetane
            self.methane = methane
        }
    }

    public var name: String
    public var aliases: [String]
    public var mixture: ChemMixture
    public var state: State
    public var ratings: Ratings
    public var source: String

    public init(name: String, aliases: [String] = [], mixture: ChemMixture, state: State, ratings: Ratings = Ratings(), source: String) {
        self.name = name
        self.aliases = aliases
        self.mixture = mixture
        self.state = state
        self.ratings = ratings
        self.source = source
    }

    /// Moles of oxygen a kilogram of it takes to burn to CO₂ and water; its own oxygen counts, its nitrogen stays nitrogen.
    private func oxygenDemand() throws(ChemError) -> Double {
        let atoms = try mixture.atomsPerKilogram()
        return atoms[.C, default: 0] + atoms[.H, default: 0] / 4 - atoms[.O, default: 0] / 2
    }

    /// Kilograms of dry air for a kilogram of fuel at λ = 1.
    public func stoichiometricAirFuel() throws(ChemError) -> Double {
        try oxygenDemand() / ChemAir.oxygen * ChemAir.molarMass
    }

    /// Kilograms of CO₂ from a kilogram burnt.
    public func carbonDioxidePerKilogram() throws(ChemError) -> Double {
        try mixture.atomsPerKilogram()[.C, default: 0] * Self.carbonDioxide.molarMass
    }

    /// J/kg: the heat given when a kilogram, at 298.15 K and in its own state, burns to CO₂ and water vapour.
    public func lowerHeatingValue() throws(ChemError) -> Double {
        var formed = 0.0
        for (part, fraction) in zip(mixture.parts, try mixture.massFractions()) {
            formed += fraction / part.substance.molarMass * (try part.substance.formationEnthalpy(asLiquid: state == .liquid))
        }
        let atoms = try mixture.atomsPerKilogram()
        return formed - (try Self.productsEnthalpy(carbon: atoms[.C, default: 0], hydrogen: atoms[.H, default: 0]))
    }

    /// J/mol: what it takes to boil water at 25 °C, as the table has it: the step from the higher heating value to the lower.
    static func waterEvaporation() throws(ChemError) -> Double {
        guard let liquid = water.liquid else { throw ChemError.noLiquid(water.name) }
        return liquid.evaporationHeat * water.molarMass
    }

    /// J: the heats of formation of the CO₂ and the water vapour that `carbon` and `hydrogen` moles of atoms burn to.
    static func productsEnthalpy(carbon: Double, hydrogen: Double) throws(ChemError) -> Double {
        carbon * (try carbonDioxide.formationEnthalpy(asLiquid: false)) + hydrogen / 2 * (try water.formationEnthalpy(asLiquid: false))
    }

    /// J per kilogram of air and fuel at λ = 1: nearly the same for every hydrocarbon, which is why engines make nearly the same power on them.
    public func energyPerStoichiometricMixture() throws(ChemError) -> Double {
        try lowerHeatingValue() / (1 + stoichiometricAirFuel())
    }

    /// J/kg to evaporate it from a liquid, its parts' heats added by mass.
    public func evaporationHeat() throws(ChemError) -> Double { try liquidSum(\.evaporationHeat) }

    /// J/(kg·K) as a liquid.
    public func liquidHeatCapacity() throws(ChemError) -> Double { try liquidSum(\.heatCapacity) }

    private func liquidSum(_ property: KeyPath<ChemLiquid, Double>) throws(ChemError) -> Double {
        var sum = 0.0
        for (part, fraction) in zip(mixture.parts, try mixture.massFractions()) {
            guard let liquid = part.substance.liquid else { throw ChemError.noLiquid(part.substance.name) }
            sum += fraction * liquid[keyPath: property]
        }
        return sum
    }

    /// kg/m³ as a liquid, its parts' volumes added.
    public func density() throws(ChemError) -> Double {
        var volume = 0.0
        for (part, fraction) in zip(mixture.parts, try mixture.massFractions()) {
            guard let liquid = part.substance.liquid else { throw ChemError.noLiquid(part.substance.name) }
            volume += fraction / liquid.density
        }
        return 1 / volume
    }

    private static func substance(_ name: String) -> ChemSubstance {
        guard let found = ChemSubstances.named(name) else { preconditionFailure("the table lacks \(name)") }
        return found
    }

    private static let carbonDioxide = substance("CO2")
    private static let water = substance("H2O")
}
