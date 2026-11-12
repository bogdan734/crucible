import Foundation

/// Gas of one state in a closed space a pipe opens into: a plenum, a collector, a silencer; or the room, which no flow changes.
public struct EngineVolume: Sendable {
    /// m³.
    public let volume: Double
    public let gas: EngineGas
    /// Whether flows leave it as it is, as the room is.
    public let fixed: Bool
    /// kg, its internal energy in J (zero at 0 K, as the pipe's), and kg of burnt gas.
    private(set) var mass: Double
    private(set) var energy: Double
    private(set) var burntMass: Double

    public init(volume: Double, pressure: Double, temperature: Double, burnt: Double = 0, gas: EngineGas) {
        self.init(volume: volume, pressure: pressure, temperature: temperature, burnt: burnt, gas: gas, fixed: false)
    }

    private init(volume: Double, pressure: Double, temperature: Double, burnt: Double, gas: EngineGas, fixed: Bool) {
        let (gamma, constant) = gas.mixed(burnt)
        self.volume = volume
        self.gas = gas
        self.fixed = fixed
        mass = pressure * volume / (constant * temperature)
        energy = mass * constant / (gamma - 1) * temperature
        burntMass = mass * burnt
    }

    /// The room round the engine at `pressure` Pa and `temperature` K.
    public static func room(pressure: Double, temperature: Double, gas: EngineGas) -> EngineVolume {
        EngineVolume(volume: 1, pressure: pressure, temperature: temperature, burnt: 0, gas: gas, fixed: true)
    }

    public var burnt: Double { burntMass / mass }
    var mixture: (gamma: Double, constant: Double) { gas.mixed(burnt) }
    public var temperature: Double { energy / (mass * mixture.constant / (mixture.gamma - 1)) }
    public var pressure: Double { mass * mixture.constant * temperature / volume }

    /// Takes in `mass` kg carrying `energy` J and `burnt` kg of burnt gas (all below 0 when they leave), unless it is the room.
    mutating func receive(mass: Double, energy: Double, burnt: Double) {
        guard !fixed else { return }
        self.mass += mass
        self.energy += energy
        burntMass += burnt
    }
}
