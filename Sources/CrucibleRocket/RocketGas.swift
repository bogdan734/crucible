import CrucibleChem
import Foundation

/// A kilogram of burnt gas, a mixture of ideal gases: the moles of each species at a temperature (K) and pressure (Pa), with what the
/// rocket asks of it worked out from NASA's fits: J/kg of enthalpy counting the heats of formation, J/(kg K) of entropy and of heat
/// capacity at the composition as it stands (frozen).
public struct RocketGas: Equatable, Sendable {
    public let species: [ChemSubstance]
    /// mol of each of `species` in the kilogram.
    public let amounts: [Double]
    public let temperature: Double
    public let pressure: Double
    public let enthalpy: Double
    public let entropy: Double
    public let heatCapacity: Double

    init(species: [ChemSubstance], amounts: [Double], temperature: Double, pressure: Double) throws(ChemError) {
        let total = amounts.reduce(0, +), gasConstant = NASA7.gasConstant
        var (enthalpy, entropy, heat) = (0.0, 0.0, 0.0)
        for (substance, moles) in zip(species, amounts) where moles > 0 {
            guard let fit = substance.gas else { throw ChemError.noGas(substance.name) }
            enthalpy += moles * (try fit.enthalpy(temperature))
            entropy += moles * (try fit.entropy(temperature) - gasConstant * log(moles / total * pressure / ChemEquilibrium.standardPressure))
            heat += moles * (try fit.heatCapacity(temperature))
        }
        (self.species, self.amounts, self.temperature, self.pressure) = (species, amounts, temperature, pressure)
        (self.enthalpy, self.entropy, self.heatCapacity) = (enthalpy, entropy, heat)
    }

    /// kg/mol of the mixture.
    public var molarMass: Double { 1 / amounts.reduce(0, +) }

    /// The ratio of the heat capacities with the composition frozen.
    public var gamma: Double { heatCapacity / (heatCapacity - NASA7.gasConstant / molarMass) }

    /// mol of each species by name.
    public var moles: [String: Double] { Dictionary(uniqueKeysWithValues: zip(species.map(\.name), amounts)) }

    /// The mole fraction of the species named; nothing for one the gas does not hold.
    public func fraction(_ name: String) -> Double {
        guard let index = species.firstIndex(where: { $0.name == name }) else { return 0 }
        return amounts[index] * molarMass
    }

    /// The same moles at another temperature and pressure: the gas as a frozen expansion leaves it.
    public func frozen(at temperature: Double, pressure: Double) throws(ChemError) -> RocketGas {
        try RocketGas(species: species, amounts: amounts, temperature: temperature, pressure: pressure)
    }
}
