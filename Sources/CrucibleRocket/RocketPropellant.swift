import CrucibleChem

/// A rocket propellant as it is loaded, a kilogram of it: the moles of each element in it, its enthalpy counting the heat of formation
/// (NASA's assigned enthalpy where it is stored), J/kg, the temperature it is stored at, K, its density, kg/m³, and where the numbers
/// come from.
public struct RocketPropellant: Equatable, Sendable {
    public var name: String
    public var aliases: [String]
    public var atoms: [ChemElement: Double]
    public var enthalpy: Double
    public var temperature: Double
    public var density: Double
    public var source: String
    /// J/kg: how far `enthalpy` may be off, for a substance of one's own whose heat of formation is an estimate; 0 for the table's.
    public var enthalpySpread: Double = 0

    public init(
        name: String, aliases: [String], atoms: [ChemElement: Double], enthalpy: Double, temperature: Double, density: Double, source: String
    ) {
        self.name = name
        self.aliases = aliases
        self.atoms = atoms
        self.enthalpy = enthalpy
        self.temperature = temperature
        self.density = density
        self.source = source
    }

    /// A propellant of one substance: its formula, its molar mass, kg/mol, and its molar enthalpy as loaded, J/mol.
    public init(
        name: String, aliases: [String], formula: [ChemElement: Double], molarMass: Double, molarEnthalpy: Double, temperature: Double,
        density: Double, source: String
    ) {
        self.init(
            name: name, aliases: aliases, atoms: formula.mapValues { $0 / molarMass }, enthalpy: molarEnthalpy / molarMass,
            temperature: temperature, density: density, source: source)
    }
}
