import CrucibleChem

/// A rocket's combustion chamber: the propellants burnt to equilibrium at constant enthalpy and pressure, the gas at rest (Gordon and
/// McBride's rocket problem with an infinite-area combustor, NASA RP-1311).
public enum RocketChamber {
    /// The species a chamber's gas may hold: the products of hydrogen, oxygen, carbon, nitrogen and chlorine with their dissociated ones.
    /// Those of an element the propellants lack are left out.
    public static let products: [ChemSubstance] = ["H2O", "H2", "O2", "OH", "H", "O", "HO2", "H2O2", "CO2", "CO", "N2", "NO", "N", "NH3", "HCl", "Cl", "Cl2"]
        .map { name in
            guard let found = ChemSubstances.named(name) else { preconditionFailure("the table lacks \(name)") }
            return found
        }

    /// A kilogram of `oxidizer` and `fuel` at `mixtureRatio`, oxidizer over fuel by mass, burnt at `pressure` (Pa).
    public static func burn(oxidizer: RocketPropellant, fuel: RocketPropellant, mixtureRatio: Double, pressure: Double) throws(ChemError) -> RocketGas {
        let share = mixtureRatio / (1 + mixtureRatio)
        var atoms: [ChemElement: Double] = [:]
        for (propellant, part) in [(oxidizer, share), (fuel, 1 - share)] {
            for (element, moles) in propellant.atoms { atoms[element, default: 0] += part * moles }
        }
        let usable = products.filter { $0.formula.keys.allSatisfy { atoms[$0, default: 0] > 0 } }
        let enthalpy = share * oxidizer.enthalpy + (1 - share) * fuel.enthalpy
        let burnt = try ChemEquilibrium.adiabatic(atoms: atoms, enthalpy: enthalpy, pressure: pressure, products: usable)
        return try RocketGas(species: usable, amounts: usable.map { burnt.moles[$0.name] ?? 0 }, temperature: burnt.temperature, pressure: pressure)
    }
}
