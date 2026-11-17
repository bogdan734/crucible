import CrucibleChem

extension RocketPropellant {
    /// A substance of one's own as it is loaded at 298.15 K: the liquid where it has one, else the gas at one atmosphere, with its heat
    /// of formation in that state and how far its estimate may be off.
    public init(_ substance: ChemSubstance) throws(ChemError) {
        let molar = substance.molarMass, liquid = substance.liquid != nil
        self.init(
            name: substance.name, aliases: substance.aliases, formula: substance.formula, molarMass: molar,
            molarEnthalpy: try substance.formationEnthalpy(asLiquid: liquid), temperature: 298.15,
            density: substance.liquid?.density ?? 101_325 * molar / (NASA7.gasConstant * 298.15), source: substance.source)
        enthalpySpread = substance.formationSpread(asLiquid: liquid) / molar
    }
}
