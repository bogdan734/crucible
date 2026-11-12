import CrucibleChem
import Foundation

/// The oil's heat at steady state: a share of the friction turns to heat in the oil (bearings, cams; the rest reaches the coolant
/// through the liner), and leaves through the oil cooler to the coolant, an exchanger whose coolant side is far the larger
/// (ε = 1 − e^(−UA/C)), and through the sump to the air round it.
public struct EngineOilCooling: Equatable, Sendable {
    public var share: Double
    /// W/K of the oil cooler and of the sump to the air.
    public var coolerConductance: Double
    public var sumpConductance: Double
    /// m³/s the oil pump delivers at `pumpReference` rpm, in proportion to the engine's speed.
    public var flow: Double
    public var pumpReference: Double

    public init(share: Double, coolerConductance: Double, sumpConductance: Double, flow: Double, pumpReference: Double) {
        self.share = share
        self.coolerConductance = coolerConductance
        self.sumpConductance = sumpConductance
        self.flow = flow
        self.pumpReference = pumpReference
    }

    /// The oil's temperature, K, where `friction` W puts heat into it and the cooler and sump take it to the coolant and air at their
    /// temperatures; and the heat each takes, W. The balance is linear in the oil's temperature.
    public func settle(friction: Double, oil: EngineOil, rpm: Double, coolant: Double, air: Double) -> (temperature: Double, toCoolant: Double, toAir: Double) {
        let rate = oil.density * flow * rpm / pumpReference * oil.heatCapacity
        let cooled = rate > 0 ? (1 - exp(-coolerConductance / rate)) * rate : 0
        let temperature = (share * friction + cooled * coolant + sumpConductance * air) / (cooled + sumpConductance)
        return (temperature, cooled * (temperature - coolant), sumpConductance * (temperature - air))
    }
}

/// The engine, its coolant, walls and oil settled together: the bench is run at a wall and oil temperature; what the gas loses to the
/// walls and the friction's share into the liner go to the coolant circuit, which settles; the wall between the gas and the coolant
/// (gas film, the wall's conduction, the coolant's film in its gallery in series) and the oil then settle too; the bench is run again
/// half way toward them, until both move by under a tenth of a kelvin.
public enum EngineThermal {
    public struct Settled: Equatable, Sendable {
        public var point: EnginePoint
        public var coolant: EngineCoolingCircuit.State
        /// K.
        public var wallTemperature: Double
        public var oilTemperature: Double
        public var iterations: Int
    }

    public static func settle(
        _ spec: EngineSpec, fuel: ChemFuel, rpm: Double, cooling: EngineCoolingCircuit, oilCooling: EngineOilCooling, vehicleSpeed: Double,
        ambient: (temperature: Double, pressure: Double), gallery: (speed: Double, diameter: Double), wall: (thickness: Double, conductivity: Double)
    ) throws -> Settled {
        var running = spec
        for iteration in 1...40 {
            guard let point = try EngineBench.sweep(running, fuel: fuel, speeds: [rpm]).first else { throw EngineError.noTemperature }
            let friction = point.fmep * spec.geometry.displacement * Double(spec.cylinders) * rpm / 120
            let coolant = try cooling.settle(heat: point.heatToWalls + (1 - oilCooling.share) * friction, rpm: rpm, vehicleSpeed: vehicleSpeed, ambient: ambient)
            let film = try cooling.coolant.filmCoefficient(speed: gallery.speed, diameter: gallery.diameter, temperature: coolant.coolantTemperature).coefficient
            let walls = EngineWear.wallTemperature(
                gasFilm: point.gasFilm, gasTemperature: point.gasTemperature, coolantFilm: film, coolantTemperature: coolant.coolantTemperature,
                thickness: wall.thickness, conductivity: wall.conductivity
            ).wall
            let oil = oilCooling.settle(friction: friction, oil: spec.oil, rpm: rpm, coolant: coolant.coolantTemperature, air: ambient.temperature).temperature
            if abs(walls - running.wallTemperature) < 0.1 && abs(oil - running.oilTemperature) < 0.1 {
                return Settled(point: point, coolant: coolant, wallTemperature: walls, oilTemperature: oil, iterations: iteration)
            }
            (running.wallTemperature, running.oilTemperature) = ((running.wallTemperature + walls) / 2, (running.oilTemperature + oil) / 2)
        }
        throw EngineError.noTemperature
    }
}
