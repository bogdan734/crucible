import Foundation

extension ChemEstimates {
    /// The liquid at room temperature, each number typed or estimated: the heat of evaporation at 298.15 K (which it returns), the
    /// density at 293.15 K, and at 298.15 K the heat capacity, the viscosity and the conductivity. `critical` is the critical
    /// temperature, K, pressure, Pa, and volume, m³/mol; `evaporationAtBoiling` Joback's heat of evaporation at the boiling point,
    /// J/mol; `gasHeat` the gas's heat capacity at 298.15 K, J/(mol·K), when the groups give one.
    mutating func estimateLiquid(
        boiling: Double, critical: (temperature: Double, pressure: Double, volume: Double), evaporationAtBoiling: Double, gasHeat: Double?
    ) -> ChemEstimate {
        let (tc, pc, vc) = critical
        let molar = molarMass, grams = molar * 1000, count = ChemElement.sum(over: structure.formula) { _ in 1 }
        let evaporation: ChemEstimate
        if let heat = typed.evaporationHeat {
            evaporation = .typed(heat * molar)
        } else {
            // Watson's rule from the boiling point down to room temperature.
            let heat = evaporationAtBoiling * pow((1 - 298.15 / tc) / (1 - boiling / tc), 0.38)
            evaporation = ChemEstimate(heat, spread: 0.08 * heat)
        }
        values[.evaporationHeat] = evaporation
        if let density = typed.density {
            values[.density] = .typed(density)
        } else {
            // Tyn and Calus's volume at the boiling point, carried to 293.15 K by Rackett's ratio.
            let compressibility = pc * vc / (NASA7.gasConstant * tc)
            let volume = 0.285 * pow(vc * 1e6, 1.048) * 1e-6 * pow(compressibility, pow(1 - 293.15 / tc, 2.0 / 7) - pow(1 - boiling / tc, 2.0 / 7))
            let density = molar / volume
            values[.density] = ChemEstimate(density, spread: (structure.atoms.count > 12 ? 0.15 : 0.05) * density)
        }
        if let heat = typed.heatCapacityLiquid {
            values[.heatCapacityLiquid] = .typed(heat * molar)
        } else if let gasHeat {
            // Rowlinson's rule as Poling gives it; for a hydrogen-bond donor it runs high and Dadgostar and Shaw's low, so their middle
            // is taken with half their gap as its spread.
            let reduced = 298.15 / tc, omega = Self.acentric(boiling: boiling, criticalTemperature: tc, criticalPressure: pc)
            let rowlinson = gasHeat + NASA7.gasConstant * (1.586 + 0.49 / (1 - reduced) + omega * (4.2775 + 6.3 * cbrt(1 - reduced) / reduced + 0.4355 / (1 - reduced)))
            if !Self.donors.isDisjoint(with: groups.counts.keys) {
                let shaw = Self.dadgostarShaw(298.15, atomsPerGram: count / grams) * grams
                let middle = (rowlinson + shaw) / 2
                values[.heatCapacityLiquid] = ChemEstimate(middle, spread: max(abs(rowlinson - shaw) / 2, 0.10 * middle))
            } else {
                values[.heatCapacityLiquid] = ChemEstimate(rowlinson, spread: (Self.dipoles.isDisjoint(with: groups.counts.keys) ? 0.05 : 0.15) * rowlinson)
            }
        }
        // Joback's viscosity misses a liquid of two hydroxyls or more by half and worse: none is given.
        let hydroxyls = [ChemGroup.alcohol, .phenol, .acid].reduce(0) { $0 + (groups.counts[$1] ?? 0) }
        if let viscosity = typed.viscosity {
            values[.viscosity] = .typed(viscosity)
        } else if hydroxyls < 2, let a = groups.sum(.viscosityA), let b = groups.sum(.viscosityB) {
            let viscosity = grams * exp((a - 597.82) / 298.15 + b - 11.202)
            values[.viscosity] = ChemEstimate(viscosity, spread: 0.25 * viscosity)
        }
        if let conductivity = typed.conductivity {
            values[.conductivity] = .typed(conductivity)
        } else {
            // Sato and Riedel.
            let conductivity = 1.1053 / grams.squareRoot() * (3 + 20 * pow(1 - 298.15 / tc, 2.0 / 3)) / (3 + 20 * pow(1 - boiling / tc, 2.0 / 3))
            values[.conductivity] = ChemEstimate(conductivity, spread: 0.15 * conductivity)
        }
        return evaporation
    }
}
