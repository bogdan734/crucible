extension ChemEstimates {
    /// The substance these estimates make, to stand beside the table's: its gas by NASA's fit when a heat of formation and a heat
    /// capacity are both there (without them it can be a coolant's part but cannot be burnt), its liquid when it boils at 298.15 K or
    /// above and its density, heat of evaporation and heat capacity are all there. Each number keeps how it was got in `estimated`.
    public func substance(name: String, aliases: [String] = []) -> ChemSubstance {
        let molar = molarMass
        var gas: NASA7?
        if let fit = heatCapacityFit, let formation = values[.formationEnthalpy] {
            gas = Self.gas(fit, ranges: [200, Self.knee, Self.top], formation: formation.value, entropy: values[.entropy]?.value)
        }
        var liquid: ChemLiquid?
        if let density = values[.density], let evaporation = values[.evaporationHeat], let heat = values[.heatCapacityLiquid] {
            liquid = ChemLiquid(
                density: density.value, evaporationHeat: evaporation.value / molar, heatCapacity: heat.value / molar, viscosity: values[.viscosity]?.value,
                conductivity: values[.conductivity]?.value, boiling: values[.boiling]?.value, freezing: typed.freezing,
                source: "estimated from the structure's groups, but for what was typed")
        }
        return ChemSubstance(
            name: name, aliases: aliases, formula: structure.formula, gas: gas, liquid: liquid,
            source: "a substance of one's own: Joback's groups and corresponding states, each number an estimate with its spread unless typed", estimated: values)
    }
}
