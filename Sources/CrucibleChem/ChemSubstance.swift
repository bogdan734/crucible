import Foundation

/// A substance of the table: what it is made of and how it behaves as a gas, with where the numbers come from.
public struct ChemSubstance: Equatable, Sendable {
    /// Its formula as the table keys it, `CO2`; unique in the table.
    public var name: String
    /// Other names it is asked by, in English and Russian.
    public var aliases: [String]
    /// Atoms in one molecule; a mixture standing for a fuel may have fractions.
    public var formula: [ChemElement: Double]
    public var gas: NASA7?
    public var liquid: ChemLiquid?
    public var source: String
    /// For a substance of one's own, how each of its numbers was got: typed, or estimated with its spread. Empty for the table's.
    public var estimated: [ChemProperty: ChemEstimate]

    public init(
        name: String, aliases: [String], formula: [ChemElement: Double], gas: NASA7?, liquid: ChemLiquid?, source: String, estimated: [ChemProperty: ChemEstimate] = [:]
    ) {
        self.name = name
        self.aliases = aliases
        self.formula = formula
        self.gas = gas
        self.liquid = liquid
        self.source = source
        self.estimated = estimated
    }

    /// kg/mol.
    public var molarMass: Double { formula.reduce(0) { $0 + $1.key.atomicMass * $1.value } }

    /// J/mol at 298.15 K: the gas's from its fit, a liquid's less its heat of evaporation.
    public func formationEnthalpy(asLiquid: Bool) throws(ChemError) -> Double {
        guard let gas else { throw ChemError.noGas(name) }
        let vapour = try gas.enthalpy(298.15)
        guard asLiquid else { return vapour }
        guard let liquid else { throw ChemError.noLiquid(name) }
        return vapour - liquid.evaporationHeat * molarMass
    }
}
