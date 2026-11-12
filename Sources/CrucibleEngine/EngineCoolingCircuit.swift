import CrucibleChem
import Foundation

/// An engine's cooling circuit at steady state. The pump drives the coolant round in proportion to the engine's speed; the thermostat
/// sends a share of it through the radiator, none below its opening temperature and all of it from its full one; the radiator, a
/// crossflow exchanger with neither stream mixed, gives its heat to the air the car's speed and the fan push through its face. Its
/// conductance grows as the 0.6 power of the air's mass flow (the air side dominates; the exponent of fin-and-tube correlations, as
/// remembered: не проверено). The fan runs above its switching temperature; where it would cool the coolant below that, it cycles and
/// the coolant sits at its switching temperature.
public struct EngineCoolingCircuit: Equatable, Sendable {
    public var coolant: ChemCoolant
    /// m³/s at `pumpReference` rpm of the engine.
    public var pumpFlow: Double
    public var pumpReference: Double
    /// K the thermostat starts to open at and is fully open at.
    public var thermostatOpens: Double
    public var thermostatFull: Double
    /// m² of the radiator's face, and its conductance UA, W/K, at `ratedAirSpeed` m/s through that face in air of 1.204 kg/m³.
    public var radiatorArea: Double
    public var radiatorConductance: Double
    public var ratedAirSpeed: Double
    /// The share of the car's speed that reaches the radiator's face through the grille.
    public var ramShare: Double
    /// m/s the fan draws through the face, and the coolant temperature it switches on at, K.
    public var fanSpeed: Double
    public var fanOn: Double

    public init(
        coolant: ChemCoolant, pumpFlow: Double, pumpReference: Double, thermostatOpens: Double, thermostatFull: Double, radiatorArea: Double,
        radiatorConductance: Double, ratedAirSpeed: Double, ramShare: Double, fanSpeed: Double, fanOn: Double
    ) {
        (self.coolant, self.pumpFlow, self.pumpReference) = (coolant, pumpFlow, pumpReference)
        (self.thermostatOpens, self.thermostatFull) = (thermostatOpens, thermostatFull)
        (self.radiatorArea, self.radiatorConductance, self.ratedAirSpeed, self.ramShare) = (radiatorArea, radiatorConductance, ratedAirSpeed, ramShare)
        (self.fanSpeed, self.fanOn) = (fanSpeed, fanOn)
    }

    public enum Problem: Error, Equatable {
        /// No air through the radiator: the car stands and has no fan.
        case noAir
        case coolant(String)
    }

    /// Where the circuit settles: the coolant's temperature leaving the engine, K; the thermostat's opening; the air's speed through the
    /// radiator's face, m/s; whether the fan runs; the heat the radiator gives the air, W; the coolant's boiling point at one
    /// atmosphere, K, and whether the coolant is past it.
    public struct State: Equatable, Sendable {
        public var coolantTemperature: Double
        public var thermostatOpening: Double
        public var airSpeed: Double
        public var fanRunning: Bool
        public var rejected: Double
        public var boilingPoint: Double
        public var overheated: Bool
    }

    /// The circuit carrying `heat` W from the engine at `rpm`, the car at `vehicleSpeed` m/s through air at `ambient` K and Pa.
    public func settle(heat: Double, rpm: Double, vehicleSpeed: Double, ambient: (temperature: Double, pressure: Double)) throws(Problem) -> State {
        let properties: (density: Double, heatCapacity: Double, viscosity: Double, conductivity: Double), boiling: Double
        do { (properties, boiling) = (try coolant.properties(at: thermostatFull), try coolant.boiling()) } catch { throw .coolant(error.description) }
        let airDensity = ambient.pressure / (287.05 * ambient.temperature), ram = ramShare * vehicleSpeed
        let pumped = properties.density * pumpFlow * rpm / pumpReference
        /// W the radiator sheds with the coolant at `temperature` and the air through it at `speed`, and the thermostat's opening.
        func shed(_ temperature: Double, speed: Double) -> (heat: Double, opening: Double) {
            let opening = min(1, max(0, (temperature - thermostatOpens) / (thermostatFull - thermostatOpens)))
            let air = airDensity * speed * radiatorArea, rated = 1.204 * ratedAirSpeed * radiatorArea
            let (coolantRate, airRate) = (pumped * opening * properties.heatCapacity, air * 1006)
            let (least, most) = (min(coolantRate, airRate), max(coolantRate, airRate))
            guard least > 0 else { return (0, opening) }
            let conductance = radiatorConductance * pow(air / rated, 0.6)
            let effectiveness = EngineHeatExchanger.effectiveness(ntu: conductance / least, capacityRatio: least / most, arrangement: .crossflowUnmixed)
            return (effectiveness * least * (temperature - ambient.temperature), opening)
        }
        /// The coolant temperature that sheds `heat` with the air at `speed`, by bisection up to 500 K above the air.
        func balance(speed: Double) -> Double {
            var (low, high) = (ambient.temperature, ambient.temperature + 500)
            for _ in 0..<200 {
                let middle = (low + high) / 2
                if shed(middle, speed: speed).heat < heat { low = middle } else { high = middle }
            }
            return (low + high) / 2
        }
        func state(_ temperature: Double, speed: Double, fan: Bool) -> State {
            let found = shed(temperature, speed: speed)
            return State(
                coolantTemperature: temperature, thermostatOpening: found.opening, airSpeed: speed, fanRunning: fan, rejected: found.heat,
                boilingPoint: boiling, overheated: temperature > boiling)
        }
        let blowing = (ram * ram + fanSpeed * fanSpeed).squareRoot()
        if ram > 0 {
            let without = balance(speed: ram)
            if without <= fanOn || fanSpeed == 0 { return state(without, speed: ram, fan: false) }
        }
        guard blowing > 0 else { throw .noAir }
        let with = balance(speed: blowing)
        // The fan would cool it below where it switches on: it cycles, and the coolant sits there.
        return with < fanOn ? state(fanOn, speed: blowing, fan: true) : state(with, speed: blowing, fan: true)
    }
}
