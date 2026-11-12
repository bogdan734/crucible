/// What the cycle refuses.
public enum EngineError: Error, Equatable, Sendable {
    /// A burnt-gas state beyond the table, K and Pa.
    case outOfTable(temperature: Double, pressure: Double)
    /// No temperature holds the cylinder's energy.
    case noTemperature
}

/// The gas per kilogram at one temperature: internal energy with the heats of formation, J/kg, its rise per kelvin at constant
/// volume, J/(kg·K), and its gas constant, J/(kg·K).
public struct EngineFluidState: Equatable, Sendable {
    public var energy: Double
    public var heatCapacity: Double
    public var gasConstant: Double

    public init(energy: Double, heatCapacity: Double, gasConstant: Double) {
        self.energy = energy
        self.heatCapacity = heatCapacity
        self.gasConstant = gasConstant
    }
}

/// What fills the cylinder: a fresh charge, and the burnt gas it becomes. Burning changes the make-up at the same energy, so the
/// heat of the fuel shows up as temperature through the heats of formation, never as a separate source.
public protocol EngineFluid: Sendable {
    func unburnt(_ temperature: Double) throws -> EngineFluidState
    func burnt(_ temperature: Double, pressure: Double) throws -> EngineFluidState
}

/// An ideal gas of constant heat capacity that gives `heatRelease` J/kg when it burns: what Otto's cycle is worked with.
public struct EngineIdealGas: EngineFluid {
    public var heatCapacity: Double
    public var gasConstant: Double
    public var heatRelease: Double

    public init(heatCapacity: Double, gasConstant: Double, heatRelease: Double) {
        self.heatCapacity = heatCapacity
        self.gasConstant = gasConstant
        self.heatRelease = heatRelease
    }

    public func unburnt(_ temperature: Double) -> EngineFluidState {
        EngineFluidState(energy: heatCapacity * temperature + heatRelease, heatCapacity: heatCapacity, gasConstant: gasConstant)
    }

    public func burnt(_ temperature: Double, pressure: Double) -> EngineFluidState {
        EngineFluidState(energy: heatCapacity * temperature, heatCapacity: heatCapacity, gasConstant: gasConstant)
    }
}
