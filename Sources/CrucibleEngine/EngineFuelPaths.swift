import CrucibleChem

/// How a fuel's make-up reaches the cylinder before it burns (`docs/research/2026-11-12-fuels-note.md` §2): the air its gas takes
/// the place of, and the cooling of the charge as its liquid evaporates.
public enum EngineFuelPaths {
    /// The share by volume of the fresh charge that is the fuel's gas or vapour at `lambda`: the air a port-fed gas leaves out.
    public static func displacedAir(fuel: ChemFuel, lambda: Double) throws -> Double {
        var fuelMoles = 0.0
        for (part, fraction) in zip(fuel.mixture.parts, try fuel.mixture.massFractions()) { fuelMoles += fraction / part.substance.molarMass }
        let airMoles = lambda * (try fuel.stoichiometricAirFuel()) / ChemAir.molarMass
        return fuelMoles / (fuelMoles + airMoles)
    }

    /// K the charge cools by at most as a liquid fuel evaporates into the air it is mixed with at `lambda`:
    /// h_fg / (λ (A/F)ₛ c_p,air + c_p,fuel), the air's heat capacity at 300 K. A gas cools nothing.
    public static func chargeCooling(fuel: ChemFuel, lambda: Double) throws -> Double {
        guard fuel.state == .liquid else { return 0 }
        var air = 0.0
        for part in ChemAir.parts {
            guard let fit = part.substance.gas else { throw ChemError.noGas(part.substance.name) }
            air += part.share * (try fit.heatCapacity(300))
        }
        return try fuel.evaporationHeat() / (lambda * (try fuel.stoichiometricAirFuel()) * air / ChemAir.molarMass + (try fuel.liquidHeatCapacity()))
    }
}
