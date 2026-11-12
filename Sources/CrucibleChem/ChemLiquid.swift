/// A substance as a liquid at room temperature, with where its numbers come from.
public struct ChemLiquid: Equatable, Sendable {
    /// kg/m³ near 20 °C.
    public var density: Double
    /// J/kg at 25 °C.
    public var evaporationHeat: Double
    /// J/(kg·K) at 25 °C.
    public var heatCapacity: Double
    public var source: String

    public init(density: Double, evaporationHeat: Double, heatCapacity: Double, source: String) {
        self.density = density
        self.evaporationHeat = evaporationHeat
        self.heatCapacity = heatCapacity
        self.source = source
    }
}
