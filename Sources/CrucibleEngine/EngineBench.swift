import CrucibleChem
import Foundation

/// Where the fuel goes in: with the air through the intake port, or straight into the cylinder once the intake has shut.
public enum EngineDelivery: String, CaseIterable, Sendable {
    case port, direct
}

/// An engine as the bench runs it: one cylinder's crank and valves, how many cylinders, what it breathes and burns.
public struct EngineSpec: Equatable, Sendable {
    public var geometry: EngineGeometry
    public var cylinders: Int
    public var valves: EngineValves
    /// Pa and K in the intake manifold, Pa in the exhaust.
    public var intakePressure: Double
    public var intakeTemperature: Double
    public var exhaustPressure: Double
    public var lambda: Double
    public var delivery: EngineDelivery
    /// The share of a liquid fuel's heat of evaporation the charge gives up when the fuel goes in at the port; the rest comes from
    /// the hot port walls and valve. 0.3 is an estimate, не проверено; fuel injected into the cylinder takes all of it from the charge.
    public var portCooling: Double
    /// rad of crank from spark to the end of burning.
    public var burnDuration: Double
    /// The share of the charge that burns.
    public var combustionEfficiency: Double
    /// K.
    public var wallTemperature: Double
    /// Times Chen and Flynn's friction.
    public var frictionScale: Double
    /// Pa the cylinder is built for.
    public var pressureLimit: Double

    public init(
        geometry: EngineGeometry, cylinders: Int, valves: EngineValves, intakePressure: Double, intakeTemperature: Double, exhaustPressure: Double,
        lambda: Double, delivery: EngineDelivery = .port, portCooling: Double = 0.3, burnDuration: Double, combustionEfficiency: Double,
        wallTemperature: Double, frictionScale: Double, pressureLimit: Double
    ) {
        self.geometry = geometry
        self.cylinders = cylinders
        self.valves = valves
        self.intakePressure = intakePressure
        self.intakeTemperature = intakeTemperature
        self.exhaustPressure = exhaustPressure
        self.lambda = lambda
        self.delivery = delivery
        self.portCooling = portCooling
        self.burnDuration = burnDuration
        self.combustionEfficiency = combustionEfficiency
        self.wallTemperature = wallTemperature
        self.frictionScale = frictionScale
        self.pressureLimit = pressureLimit
    }
}

/// What the bench reads at one speed. Pressures are mean effective pressures over the swept volume, Pa: indicated (the four strokes),
/// pumping (the exhaust and intake strokes alone, below 0 when the engine works to breathe), friction and brake.
public struct EnginePoint: Equatable, Sendable {
    public var rpm: Double
    /// N·m and W at the crank.
    public var torque: Double
    public var power: Double
    /// kg of fuel per joule at the crank.
    public var specificConsumption: Double
    public var imep: Double
    public var pumping: Double
    public var fmep: Double
    public var bmep: Double
    /// Brake power over the fuel's heat.
    public var efficiency: Double
    public var peakPressure: Double
    /// rad after the firing top dead centre.
    public var peakAngle: Double
    /// Air trapped over the air the swept volume holds at the intake's pressure and temperature.
    public var volumetricEfficiency: Double
    /// The burnt share of the charge when the intake shuts.
    public var residual: Double
    /// What the walls see of the gas over a whole cycle: Woschni's coefficient, W/(m²·K), and the temperature it weighs, K, so that
    /// the mean heat flow into a wall at T_w is h (T − T_w).
    public var gasFilm: Double
    public var gasTemperature: Double
    public var warnings: [String]
}

public enum EngineBench {
    /// Production engines stay under this mean piston speed, m/s (Heywood §2.2).
    static let pistonSpeedLimit = 25.0

    /// The bench's crank step, rad.
    static let step = Double.pi / 360

    /// Each speed (rpm) at the spec's throttle and mixture; the spark is set so that half the charge has burnt 8° after the top, near
    /// the best torque (Heywood §9.3); the cycle is run until the charge it traps settles. A liquid fuel takes the heat it evaporates
    /// with from the charge: `portCooling` of it in the port while the air comes in, all of it in the cylinder once the intake has shut.
    public static func sweep(_ spec: EngineSpec, fuel: ChemFuel, speeds: [Double]) throws -> [EnginePoint] {
        let fresh = try EngineMixture(fuel: fuel, lambda: spec.lambda, residual: 0)
        let breathing = spec.delivery == .port ? fresh : fresh.withoutFuel()
        let evaporation = fuel.state == .liquid ? try fuel.evaporationHeat() : 0
        let heating = try fuel.lowerHeatingValue()
        let closing = spec.valves.intakeClosing - 4 * .pi
        let inlet = try fresh.unburnt(spec.intakeTemperature)
        var state = (
            mass: 0.9 * spec.intakePressure * spec.geometry.volume(at: closing) / (inlet.gasConstant * spec.intakeTemperature),
            temperature: spec.intakeTemperature + 20, residual: 0.05)
        // Wiebe's half-burnt point, as a share of the burn.
        let half = pow(-log(1 - 0.5 * (1 - exp(-5))) / 5, 1.0 / 3)
        let combustion = EngineCombustion(
            start: 8 * .pi / 180 - half * spec.burnDuration, duration: spec.burnDuration, efficiency: spec.combustionEfficiency)
        return try speeds.map { rpm in
            var closed: EngineCycleResult?, open: EngineExchange.End?
            for _ in 0..<30 {
                let cycle = try EngineCycle.closed(
                    geometry: spec.geometry, fluid: fresh.with(residual: state.residual),
                    charge: EngineCharge(mass: state.mass, temperature: state.temperature, angle: closing), opening: spec.valves.exhaustOpening,
                    combustion: combustion, wallTemperature: spec.wallTemperature, rpm: rpm, step: step)
                let burnt = spec.combustionEfficiency + (1 - spec.combustionEfficiency) * state.residual
                let exchange = try EngineExchange.run(
                    spec, fresh: breathing, mass: state.mass, temperature: cycle.temperatures[cycle.temperatures.count - 1],
                    pressure: cycle.pressures[cycle.pressures.count - 1], burnt: burnt, rpm: rpm, step: step,
                    evaporation: spec.delivery == .port ? spec.portCooling * fresh.fuelShare * evaporation : 0)
                let next = spec.delivery == .port ? (exchange.mass, exchange.temperature, exchange.burnt)
                    : try injected(exchange, spec: spec, fresh: fresh, closing: closing, evaporation: evaporation)
                let settled = abs(next.0 - state.mass) < 1e-5 * state.mass && abs(next.1 - state.temperature) < 0.05 && abs(next.2 - state.residual) < 1e-5
                (closed, open) = (cycle, exchange)
                state = next
                if settled { break }
            }
            guard let closed, let open else { throw EngineError.noTemperature }
            return point(spec, rpm: rpm, closed: closed, open: open, trapped: state.mass * (1 - state.residual), residual: state.residual,
                fuelShare: fresh.fuelShare, heating: heating, airConstant: ChemAirConstant.value)
        }
    }

    /// The charge once the fuel has been injected into the air the cylinder trapped, at the intake's temperature, and has evaporated
    /// in it: mass, temperature and residual share.
    static func injected(
        _ exchange: EngineExchange.End, spec: EngineSpec, fresh: EngineMixture, closing: Double, evaporation: Double
    ) throws -> (Double, Double, Double) {
        let air = fresh.withoutFuel()
        let unburnt = try air.unburnt(exchange.temperature), burnt = try air.burnt(exchange.temperature, pressure: exchange.pressure)
        let held = exchange.mass * ((1 - exchange.burnt) * unburnt.energy + exchange.burnt * burnt.energy)
        let fuel = exchange.mass * (1 - exchange.burnt) * fresh.fuelShare / (1 - fresh.fuelShare)
        let energy = held + fuel * (try fresh.fuelEnthalpy(spec.intakeTemperature) - evaporation)
        let mass = exchange.mass + fuel, residual = exchange.mass * exchange.burnt / mass
        let state = try EngineCycle.temperatureHolding(
            energy, mass: mass, burnt: 0, volume: spec.geometry.volume(at: closing), fluid: fresh.with(residual: residual),
            from: (exchange.temperature, exchange.pressure))
        return (mass, state.temperature, residual)
    }

    private static func point(
        _ spec: EngineSpec, rpm: Double, closed: EngineCycleResult, open: EngineExchange.End, trapped: Double, residual: Double, fuelShare: Double,
        heating: Double, airConstant: Double
    ) -> EnginePoint {
        let swept = spec.geometry.displacement, speed = spec.geometry.meanPistonSpeed(rpm: rpm)
        let imep = (closed.work + open.work) / swept
        let fmep = spec.frictionScale * EngineFriction.meanPressure(peakPressure: closed.peakPressure, meanPistonSpeed: speed)
        let bmep = imep - fmep
        let torque = bmep * swept * Double(spec.cylinders) / (4 * .pi)
        let power = torque * rpm * .pi / 30
        let fuelFlow = trapped * fuelShare * Double(spec.cylinders) * rpm / 120
        let air = trapped * (1 - fuelShare), airDensity = spec.intakePressure / (airConstant * spec.intakeTemperature)
        var warnings: [String] = []
        if speed > pistonSpeedLimit {
            warnings.append(String(format: "mean piston speed %.1f m/s is above the %.0f m/s production engines keep under", speed, pistonSpeedLimit))
        }
        if closed.peakPressure > spec.pressureLimit {
            warnings.append(String(format: "peak pressure %.0f bar is above the %.0f bar the cylinder is built for", closed.peakPressure / 1e5, spec.pressureLimit / 1e5))
        }
        return EnginePoint(
            rpm: rpm, torque: torque, power: power, specificConsumption: fuelFlow / power, imep: imep, pumping: open.pumping / swept, fmep: fmep,
            bmep: bmep, efficiency: power / (fuelFlow * heating), peakPressure: closed.peakPressure, peakAngle: closed.peakAngle, volumetricEfficiency: air / (airDensity * swept),
            residual: residual, gasFilm: (closed.filmIntegral + open.filmIntegral) / (4 * .pi),
            gasTemperature: (closed.filmTemperatureIntegral + open.filmTemperatureIntegral) / (closed.filmIntegral + open.filmIntegral), warnings: warnings)
    }
}

/// The gas constant of dry air, J/(kg·K).
enum ChemAirConstant {
    static let value = NASA7.gasConstant / ChemAir.molarMass
}
