/// What the cycle refuses.
public enum EngineError: Error, Equatable, Sendable {
    /// A burnt-gas state beyond the table, K and Pa.
    case outOfTable(temperature: Double, pressure: Double)
    /// No temperature holds the cylinder's energy.
    case noTemperature
    /// A fuel with no research octane number in a spark engine, and one with no motor octane number for an engine whose K is not 0.
    case noOctane(String)
    case noMotorOctane(String)
    /// A mixture so lean or rich that its flame-speed fit gives it no speed.
    case noFlame(String, lambda: Double)
    /// A fuel with no cetane number in a compression-ignition engine, and such an engine that does not inject into the cylinder.
    case noCetane(String)
    case portedCompression
    /// Pipes given on one side only, and a charger with pipes.
    case oneSidedDucts
    case boostedPipes
    /// An engine that breathes air given next to none to breathe.
    case noAir
    /// An engine whose breath is asked for and that has no pipes to breathe through.
    case noPipes
}

extension EngineError: CustomStringConvertible {
    public var description: String {
        switch self {
        case let .outOfTable(temperature, pressure):
            String(format: "the burnt gas reaches %.0f K at %.1f bar, beyond its table (250–3500 K, 0.2–400 bar)", temperature, pressure / 1e5)
        case .noTemperature: "no temperature holds the cylinder's energy: the cycle did not settle"
        case .noOctane(let fuel): "\(fuel) has no research octane number, so whether it knocks in a spark engine cannot be told"
        case .noMotorOctane(let fuel): "the engine's knock factor K needs the motor octane number of \(fuel), and it has none"
        case let .noFlame(fuel, lambda): String(format: "at λ %.2f a mixture of %@ is past where its flame-speed fit gives it any speed: it does not burn", lambda, fuel)
        case .noCetane(let fuel): "\(fuel) has no cetane number, so when it lights in a compression-ignition engine cannot be told"
        case .portedCompression: "a compression-ignition engine injects its fuel into the cylinder: set its delivery to direct"
        case .oneSidedDucts: "give the pipes of both the intake and the exhaust, or of neither"
        case .boostedPipes: "a charger is counted on the bench without pipes; give it without the intake and exhaust ducts"
        case .noAir: "an engine that breathes air does not run without it, in space or above the air: a rocket carries its oxidizer"
        case .noPipes: "an engine's breath is followed in its pipes: give its intake and exhaust ducts"
        }
    }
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
