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
    public var source: String

    public init(name: String, aliases: [String], formula: [ChemElement: Double], gas: NASA7?, source: String) {
        self.name = name
        self.aliases = aliases
        self.formula = formula
        self.gas = gas
        self.source = source
    }

    /// kg/mol.
    public var molarMass: Double { formula.reduce(0) { $0 + $1.key.atomicMass * $1.value } }
}
