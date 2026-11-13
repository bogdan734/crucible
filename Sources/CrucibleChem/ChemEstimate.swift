/// What is estimated of a substance of one's own, each in SI per mole where it is an amount's.
public enum ChemProperty: String, CaseIterable, Sendable {
    /// K at one atmosphere.
    case boiling
    /// K, Pa and m³/mol.
    case criticalTemperature, criticalPressure, criticalVolume
    /// J/mol and J/(mol·K) of the gas at 298.15 K.
    case formationEnthalpy, entropy, heatCapacityGas
    /// J/mol of the liquid at 298.15 K: there only when a heating value of the liquid was typed, which fixes it.
    case formationEnthalpyLiquid
    /// J/mol at 298.15 K.
    case evaporationHeat
    /// kg/m³ at 293.15 K.
    case density
    /// J/(mol·K), Pa·s and W/(m·K) of the liquid at 298.15 K.
    case heatCapacityLiquid, viscosity, conductivity
}

/// A number of a substance of one's own with how it was got: typed as measured, or estimated with its spread, the typical miss in the
/// number's own unit (between seven and nine estimates in ten land inside it; it is no bound).
public struct ChemEstimate: Equatable, Sendable {
    public var value: Double
    /// 0 for a typed value.
    public var spread: Double
    public var typed: Bool

    public init(_ value: Double, spread: Double) {
        (self.value, self.spread, typed) = (value, spread, false)
    }

    /// A measured value as typed.
    public static func typed(_ value: Double) -> ChemEstimate {
        var estimate = ChemEstimate(value, spread: 0)
        estimate.typed = true
        return estimate
    }
}
