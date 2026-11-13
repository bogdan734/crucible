import Foundation

/// What a structure is like by Joback's groups and the corresponding-states rules hung on them, each number with its spread
/// (`docs/research/2026-11-13-chem-own-substance-material-note.md` §4 gives every formula with its source and the spreads as measured
/// on 37 compounds). A measured value typed in replaces its estimate and re-anchors what hangs on it.
public struct ChemEstimates: Sendable {
    /// Measured values, SI: K; J/mol of the gas at 298.15 K, or instead of it the lower heating value, J/kg, of the substance as it
    /// stands at room temperature (the liquid when it boils at 298.15 K or above); kg/m³ at 293.15 K; and of the liquid at 298.15 K
    /// J/kg, J/(kg·K), Pa·s and W/(m·K).
    public struct Typed: Equatable, Sendable {
        public var boiling: Double?
        public var formationEnthalpy: Double?
        public var lowerHeatingValue: Double?
        public var density: Double?
        public var evaporationHeat: Double?
        public var heatCapacityLiquid: Double?
        public var viscosity: Double?
        public var conductivity: Double?
        /// K; never estimated.
        public var freezing: Double?

        public init(
            boiling: Double? = nil, formationEnthalpy: Double? = nil, lowerHeatingValue: Double? = nil, density: Double? = nil, evaporationHeat: Double? = nil,
            heatCapacityLiquid: Double? = nil, viscosity: Double? = nil, conductivity: Double? = nil, freezing: Double? = nil
        ) {
            self.boiling = boiling
            self.formationEnthalpy = formationEnthalpy
            self.lowerHeatingValue = lowerHeatingValue
            self.density = density
            self.evaporationHeat = evaporationHeat
            self.heatCapacityLiquid = heatCapacityLiquid
            self.viscosity = viscosity
            self.conductivity = conductivity
            self.freezing = freezing
        }
    }

    public let structure: ChemStructure
    public let groups: ChemGroups
    public let typed: Typed
    public internal(set) var values: [ChemProperty: ChemEstimate] = [:]
    /// The gas's heat capacity over R in NASA's form, cp/R = a1 + a2 T + a3 T² + a4 T³ + a5 T⁴, below and above `Self.knee`; nil when a
    /// group has no heat capacity in the table.
    private(set) var heatCapacityFit: (low: [Double], high: [Double])?

    /// kg/mol.
    public var molarMass: Double { structure.formula.reduce(0) { $0 + $1.key.atomicMass * $1.value } }

    public init(_ structure: ChemStructure, typed: Typed = Typed()) throws(ChemStructure.Problem) {
        typealias Problem = ChemStructure.Problem
        let groups = try ChemGroups(structure)
        (self.structure, self.groups, self.typed) = (structure, groups, typed)
        guard typed.formationEnthalpy == nil || typed.lowerHeatingValue == nil else {
            throw Problem("give the heat of formation or the heating value, not both: each fixes the other")
        }
        let count = structure.formula.values.reduce(0, +)
        // Every group has a boiling increment and a heat of evaporation; the critical constants have gaps.
        guard let criticalT = groups.sum(.criticalTemperature), let criticalP = groups.sum(.criticalPressure), let criticalV = groups.sum(.criticalVolume),
            let boilingSum = groups.sum(.boiling), let evaporationSum = groups.sum(.evaporationHeat)
        else {
            let lacking = groups.lacking([.criticalTemperature, .criticalPressure, .criticalVolume]).map(\.rawValue).sorted()
            throw Problem("the table has no critical constants for \(lacking.joined(separator: ", "))")
        }
        let boiling = typed.boiling ?? Self.steinBrown(198.2 + boilingSum)
        // The boiling point over the critical temperature: 0.82 at most, and under 0 for a huge sum.
        let ratio = 0.584 + 0.965 * criticalT - criticalT * criticalT
        guard ratio > 0 else {
            throw Problem("the group sums leave no critical point above the boiling point: the molecule is past what the method holds for")
        }
        let (tc, pc, vc) = (boiling / ratio, pow(0.113 + 0.0032 * count - criticalP, -2) * 1e5, (17.5 + criticalV) * 1e-6)
        values[.boiling] = typed.boiling.map(ChemEstimate.typed) ?? ChemEstimate(boiling, spread: 15)
        values[.criticalTemperature] = ChemEstimate(tc, spread: typed.boiling == nil ? 30 : 13)
        values[.criticalPressure] = ChemEstimate(pc, spread: 0.06 * pc)
        values[.criticalVolume] = ChemEstimate(vc, spread: 0.03 * vc)

        if groups.uncovered.isEmpty, let formation = groups.sum(.formationEnthalpy), let gibbs = groups.sum(.formationGibbs) {
            let (enthalpy, energy) = ((68.29 + formation) * 1e3, (53.88 + gibbs) * 1e3)
            values[.formationEnthalpy] = ChemEstimate(enthalpy, spread: groups.wide ? 35e3 : 10e3)
            let elements = structure.formula.reduce(0) { $0 + (Self.elementEntropy[$1.key] ?? 0) * $1.value }
            values[.entropy] = ChemEstimate((enthalpy - energy) / 298.15 + elements, spread: 15)
        }
        if let formation = typed.formationEnthalpy { values[.formationEnthalpy] = .typed(formation) }

        var gasHeat: Double?
        if let a = groups.sum(.heatA), let b = groups.sum(.heatB), let c = groups.sum(.heatC), let d = groups.sum(.heatD) {
            let fit = Self.heatCapacityFit(cubic: [a - 37.93, b + 0.210, c - 3.91e-4, d + 2.06e-7], atoms: count)
            let heat = NASA7.gasConstant * Self.polynomial(fit.low, 298.15)
            (heatCapacityFit, gasHeat) = (fit, heat)
            values[.heatCapacityGas] = ChemEstimate(heat, spread: 0.03 * heat)
        }

        // A gas at room temperature has no liquid here: a typed heating value is the gas's.
        guard boiling >= 298.15 else {
            if let heating = typed.lowerHeatingValue { values[.formationEnthalpy] = .typed(try formation(burning: heating)) }
            return
        }
        let evaporation = estimateLiquid(boiling: boiling, critical: (tc, pc, vc), evaporationAtBoiling: (15.30 + evaporationSum) * 1e3, gasHeat: gasHeat)
        // A typed heating value is the liquid's: it fixes the liquid's heat of formation, and the gas's lies a heat of evaporation above.
        if let heating = typed.lowerHeatingValue {
            let liquid = try formation(burning: heating)
            values[.formationEnthalpyLiquid] = .typed(liquid)
            values[.formationEnthalpy] = ChemEstimate(liquid + evaporation.value, spread: evaporation.spread)
        }
    }

    /// The heat of formation, J/mol, of what gives `heating` J/kg when it burns to CO₂ and water vapour: the reverse of
    /// `ChemFuel.lowerHeatingValue`, on the same heats of CO₂ and water.
    private func formation(burning heating: Double) throws(ChemStructure.Problem) -> Double {
        let formula = structure.formula
        do {
            return try ChemFuel.productsEnthalpy(carbon: formula[.C, default: 0], hydrogen: formula[.H, default: 0]) + heating * molarMass
        } catch {
            throw ChemStructure.Problem(error.description)
        }
    }
}
