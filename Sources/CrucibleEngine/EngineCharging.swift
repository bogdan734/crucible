import Foundation

/// A charge-air cooler: the share of the compressor's heat it takes back toward the room's temperature, and the pressure it costs,
/// Pa per (kg/s)² of air through it.
public struct EngineIntercooler: Equatable, Sendable {
    public var effectiveness: Double
    public var loss: Double

    public init(effectiveness: Double, loss: Double) {
        self.effectiveness = effectiveness
        self.loss = loss
    }
}

/// A turbocharger at its mean over a cycle: a compressor pressing the room's air to the manifold pressure its wastegate holds, Pa, at its
/// isentropic efficiency; a turbine of an effective area, m², passing the exhaust from the back pressure it raises to the outlet at its
/// own efficiency; the shaft passing a share of the turbine's work. The efficiencies are taken constant, each the middle of a real map,
/// so the turbocharger has no surge or speed lines; its choke is the most air the compressor passes, kg/s at 1 bar and 298.15 K (nil:
/// it never chokes), and past it the manifold falls to what that air fills.
public struct EngineTurbo: Equatable, Sendable {
    public var boost: Double
    public var compressorEfficiency: Double
    public var turbineEfficiency: Double
    public var turbineArea: Double
    public var mechanicalEfficiency: Double
    public var intercooler: EngineIntercooler?
    public var choke: Double?

    public init(
        boost: Double, compressorEfficiency: Double, turbineEfficiency: Double, turbineArea: Double, mechanicalEfficiency: Double,
        intercooler: EngineIntercooler? = nil, choke: Double? = nil
    ) {
        self.boost = boost
        self.compressorEfficiency = compressorEfficiency
        self.turbineEfficiency = turbineEfficiency
        self.turbineArea = turbineArea
        self.mechanicalEfficiency = mechanicalEfficiency
        self.intercooler = intercooler
        self.choke = choke
    }
}

/// A positive-displacement supercharger driven from the crank: m³ it moves each of its turns, its turns for each of the crank's, the
/// share of that it fills, its isentropic efficiency, and the manifold pressure its bypass holds it to, Pa.
public struct EngineSupercharger: Equatable, Sendable {
    public var displacement: Double
    public var ratio: Double
    public var volumetricEfficiency: Double
    public var efficiency: Double
    public var boost: Double
    public var intercooler: EngineIntercooler?

    public init(displacement: Double, ratio: Double, volumetricEfficiency: Double, efficiency: Double, boost: Double, intercooler: EngineIntercooler? = nil) {
        self.displacement = displacement
        self.ratio = ratio
        self.volumetricEfficiency = volumetricEfficiency
        self.efficiency = efficiency
        self.boost = boost
        self.intercooler = intercooler
    }
}

/// How an engine is charged above the room's pressure.
public enum EngineBoost: Equatable, Sendable {
    case turbo(EngineTurbo)
    case supercharger(EngineSupercharger)
}

/// The mean flows of charging: the work of compressing and of expanding, and the balance of a turbocharger's shaft.
enum EngineCharging {
    typealias Gas = (gamma: Double, constant: Double)

    /// Where a turbocharger settles: the manifold's pressure and temperature, the back pressure before the turbine, the share of the
    /// exhaust its wastegate passes round it, and the compressor's power, W.
    struct Balance: Equatable {
        var manifold: Double
        var temperature: Double
        var backPressure: Double
        var wastegate: Double
        var power: Double
    }

    /// `flow` kg/s of `gas` at `temperature` pressed by `ratio` at `efficiency`: the temperature it leaves at, K, and the power it takes, W.
    static func compress(flow: Double, temperature: Double, ratio: Double, efficiency: Double, gas: Gas) -> (temperature: Double, power: Double) {
        let rise = temperature * (pow(ratio, (gas.gamma - 1) / gas.gamma) - 1) / efficiency
        return (temperature + rise, flow * gas.gamma * gas.constant / (gas.gamma - 1) * rise)
    }

    /// W `flow` kg/s of `gas` at `temperature` gives the shaft, expanding from `inlet` to `outlet` Pa at `efficiency`.
    static func expand(flow: Double, temperature: Double, inlet: Double, outlet: Double, efficiency: Double, gas: Gas) -> Double {
        efficiency * flow * gas.gamma * gas.constant / (gas.gamma - 1) * temperature * (1 - pow(outlet / inlet, (gas.gamma - 1) / gas.gamma))
    }

    /// The turbocharger `turbo` with `air` kg/s through its compressor from the room at `ambient` (Pa, K) and `exhaust` kg/s at
    /// `exhaustTemperature` K to its turbine, which lets out at `outlet` Pa: the wastegate holds the boost where the turbine can pay for
    /// it, the rest passing round; where it cannot even with all of it, the shaft settles at the boost the whole exhaust pays for.
    static func balance(
        _ turbo: EngineTurbo, air: Double, exhaust: Double, exhaustTemperature: Double, ambient: (pressure: Double, temperature: Double),
        outlet: Double, airGas: Gas, exhaustGas: Gas
    ) -> Balance {
        let loss = (turbo.intercooler?.loss ?? 0) * air * air
        func cooled(_ temperature: Double) -> Double {
            temperature - (turbo.intercooler?.effectiveness ?? 0) * (temperature - ambient.temperature)
        }
        func through(_ back: Double) -> Double {
            EngineValves.massFlow(
                area: turbo.turbineArea, upstreamPressure: back, upstreamTemperature: exhaustTemperature, downstreamPressure: outlet,
                gasConstant: exhaustGas.constant, gamma: exhaustGas.gamma)
        }
        func paid(_ flow: Double, _ back: Double) -> Double {
            turbo.mechanicalEfficiency
                * expand(flow: flow, temperature: exhaustTemperature, inlet: back, outlet: outlet, efficiency: turbo.turbineEfficiency, gas: exhaustGas)
        }
        /// The pressure in (outlet, a hundred times it] where `rising` turns from below 0 to above, by bisection.
        func crossing(_ rising: (Double) -> Double) -> Double {
            var (low, high) = (outlet, 100 * outlet)
            for _ in 0..<200 {
                let middle = (low + high) / 2
                if rising(middle) < 0 { low = middle } else { high = middle }
            }
            return (low + high) / 2
        }
        let wanted = compress(flow: air, temperature: ambient.temperature, ratio: (turbo.boost + loss) / ambient.pressure, efficiency: turbo.compressorEfficiency, gas: airGas)
        let back = crossing { paid(through($0), $0) - wanted.power }
        if through(back) <= exhaust {
            return Balance(manifold: turbo.boost, temperature: cooled(wanted.temperature), backPressure: back, wastegate: 1 - through(back) / exhaust, power: wanted.power)
        }
        // All the exhaust through the turbine, its back pressure what passes it, and the boost what that pays for.
        let full = crossing { through($0) - exhaust }
        let power = paid(exhaust, full), heat = airGas.gamma * airGas.constant / (airGas.gamma - 1)
        let ratio = pow(1 + power * turbo.compressorEfficiency / (air * heat * ambient.temperature), airGas.gamma / (airGas.gamma - 1))
        let pressed = compress(flow: air, temperature: ambient.temperature, ratio: ratio, efficiency: turbo.compressorEfficiency, gas: airGas)
        return Balance(manifold: ratio * ambient.pressure - loss, temperature: cooled(pressed.temperature), backPressure: full, wastegate: 0, power: power)
    }
}
