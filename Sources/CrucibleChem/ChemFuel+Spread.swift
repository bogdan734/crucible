extension ChemSubstance {
    /// J/mol: how far its heat of formation may be off, as the gas or as the liquid it is burnt as. 0 for the table's. A liquid whose
    /// heating value was typed has its own heat of formation fixed; otherwise the liquid's is the gas's less the heat of evaporation,
    /// and their spreads add as independent ones do.
    public func formationSpread(asLiquid: Bool) -> Double {
        let gas = estimated[.formationEnthalpy]?.spread ?? 0
        guard asLiquid else { return gas }
        if let liquid = estimated[.formationEnthalpyLiquid] { return liquid.spread }
        let evaporation = estimated[.evaporationHeat]?.spread ?? 0
        return (gas * gas + evaporation * evaporation).squareRoot()
    }
}

extension ChemFuel {
    /// J/kg: how far the lower heating value may be off for the estimates among the fuel's parts, each part's by its share and the
    /// parts' together as independent ones. 0 for a fuel of the table's substances.
    public func lowerHeatingValueSpread() throws(ChemError) -> Double {
        var squares = 0.0
        for (part, fraction) in zip(mixture.parts, try mixture.massFractions()) {
            let spread = fraction / part.substance.molarMass * part.substance.formationSpread(asLiquid: state == .liquid)
            squares += spread * spread
        }
        return squares.squareRoot()
    }

    /// The parts that are substances of one's own, each with the numbers of it that are estimates.
    public var estimatedParts: [ChemSubstance] { mixture.parts.map(\.substance).filter { !$0.estimated.isEmpty } }
}
