/// A substance as a liquid at room temperature, with where its numbers come from.
public struct ChemLiquid: Equatable, Sendable {
    /// kg/m³ near 20 °C.
    public var density: Double
    /// J/kg at 25 °C.
    public var evaporationHeat: Double
    /// J/(kg·K) at 25 °C.
    public var heatCapacity: Double
    /// What a coolant needs, nil where the table does not have it: Pa·s and W/(m·K) at 25 °C, and the boiling point at one
    /// atmosphere and the freezing point, K.
    public var viscosity: Double?
    public var conductivity: Double?
    public var boiling: Double?
    public var freezing: Double?
    public var source: String

    public init(
        density: Double, evaporationHeat: Double, heatCapacity: Double, viscosity: Double? = nil, conductivity: Double? = nil, boiling: Double? = nil,
        freezing: Double? = nil, source: String
    ) {
        self.density = density
        self.evaporationHeat = evaporationHeat
        self.heatCapacity = heatCapacity
        self.viscosity = viscosity
        self.conductivity = conductivity
        self.boiling = boiling
        self.freezing = freezing
        self.source = source
    }
}
