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
    /// The share of the intake air's molecules that are water: its humidity, which no compressor or cooler that does not wring it out
    /// changes.
    public var intakeVapour: Double
    public var lambda: Double
    public var delivery: EngineDelivery
    /// The share of a liquid fuel's heat of evaporation the charge gives up when the fuel goes in at the port; the rest comes from
    /// the hot port walls and valve. 0.3 is an estimate, не проверено; fuel injected into the cylinder takes all of it from the charge.
    public var portCooling: Double
    /// rad of crank from spark to the end of burning, on petrol at λ 1; another fuel or mixture stretches or shortens it by its flame speed.
    public var burnDuration: Double
    /// The share of the charge that burns.
    public var combustionEfficiency: Double
    /// K.
    public var wallTemperature: Double
    /// Times Chen and Flynn's friction.
    public var frictionScale: Double
    /// The oil, and its temperature in the sump, K.
    public var oil: EngineOil
    public var oilTemperature: Double
    /// The pipes it breathes through, intake and exhaust together; without them it breathes from and into constant pressures.
    public var intakeDucts: EngineDucts?
    public var exhaustDucts: EngineDucts?
    /// What charges it above the room; with it the intake's pressure and temperature are the room's, and the exhaust's the turbine's
    /// outlet.
    public var boost: EngineBoost?
    /// Pa the cylinder is built for.
    public var pressureLimit: Double
    /// Kalghatgi's K of the engine: how much of the fuel's gap between RON and MON it sees (0 for a modern engine, 0.5 the pump average).
    public var knockK: Double
    /// How the charge lights: a spark, or the heat of compression once the fuel is injected, and then how far before the top the
    /// injection starts, rad.
    public var ignition: EngineIgnition
    public var injectionTiming: Double

    public init(
        geometry: EngineGeometry, cylinders: Int, valves: EngineValves, intakePressure: Double, intakeTemperature: Double, exhaustPressure: Double,
        lambda: Double, delivery: EngineDelivery = .port, portCooling: Double = 0.3, burnDuration: Double, combustionEfficiency: Double,
        wallTemperature: Double, frictionScale: Double, pressureLimit: Double, knockK: Double = 0, ignition: EngineIgnition = .spark,
        injectionTiming: Double = 0, oil: EngineOil = EngineOil.reference.oil, oilTemperature: Double = EngineOil.reference.temperature,
        intakeDucts: EngineDucts? = nil, exhaustDucts: EngineDucts? = nil, boost: EngineBoost? = nil, intakeVapour: Double = 0
    ) {
        self.intakeVapour = intakeVapour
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
        self.knockK = knockK
        self.ignition = ignition
        self.injectionTiming = injectionTiming
        self.oil = oil
        self.oilTemperature = oilTemperature
        self.intakeDucts = intakeDucts
        self.exhaustDucts = exhaustDucts
        self.boost = boost
    }
}

/// How the charge of a cylinder lights.
public enum EngineIgnition: String, CaseIterable, Sendable {
    case spark, compression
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
    /// rad of crank the burn took: the spec's, stretched or shortened by the fuel's flame speed.
    public var burnDuration: Double
    /// rad from the start of injection to ignition in a compression-ignition engine; 0 for a spark.
    public var ignitionDelay: Double
    /// Pa per rad: the steepest rise of the cylinder pressure, which a diesel's premixed burn makes loud.
    public var pressureRise: Double
    /// rad the spark was put back from its best-torque angle to keep clear of knock, and whether knock set it.
    public var sparkRetard: Double
    public var knockLimited: Bool
    /// N·m the spark put back for knock costs: the closed work of the charge as trapped, at best spark less with the spark put back;
    /// 0 where knock does not limit it.
    public var knockCost: Double
    /// rad the cams were turned later at this speed.
    public var intakeShift: Double
    public var exhaustShift: Double
    /// K: the gas leaving through the exhaust valves, weighed by its mass.
    public var exhaustTemperature: Double
    /// W the gas loses to the cylinders' walls (head, liner and crown) over the whole cycle: what the coolant and the oil take away.
    public var heatToWalls: Double
    /// Pa in the intake manifold and before the turbine (or in the exhaust); the share of the exhaust the wastegate passes round the
    /// turbine; W a supercharger takes from the crank, already out of the torque.
    public var boostPressure: Double
    public var backPressure: Double
    public var wastegate: Double
    public var chargerPower: Double
    public var warnings: [String]
}

public enum EngineBench {
    /// Production engines stay under this mean piston speed, m/s (Heywood §2.2).
    static let pistonSpeedLimit = 25.0

    /// The bench's crank step, rad.
    static let step = Double.pi / 360

    /// The most the spark is put back from its best-torque angle to keep clear of knock, rad, and how finely the limit is found.
    static let retardLimit = 30 * Double.pi / 180
    static let retardStep = 0.5 * Double.pi / 180

    /// What the engine breathes out of its tail pipe and in at its intake's mouth through one settled cycle at `rpm`: the source of its
    /// sound. It is followed in the engine's pipes, and without a charger.
    public static func breath(_ spec: EngineSpec, fuel: ChemFuel, rpm: Double) throws -> EngineBreath {
        guard spec.intakePressure >= 1e3 else { throw EngineError.noAir }
        guard let intake = spec.intakeDucts, let exhaust = spec.exhaustDucts else { throw EngineError.noPipes }
        guard spec.boost == nil else { throw EngineError.boostedPipes }
        var waves = try EngineWaveRun(try EngineRun(spec, fuel: fuel), intake: intake, exhaust: exhaust, mode: try EngineBurnMode(spec, fuel: fuel))
        return try waves.breath(rpm)
    }

    /// Each speed (rpm) at the spec's throttle and mixture; the spark is set so that half the charge has burnt 8° after the top, near
    /// the best torque (Heywood §9.3), and put back as far as it takes for the end gas not to knock before the flame has burnt it;
    /// the cycle is run until the charge it traps settles. A liquid fuel takes the heat it evaporates with from the charge:
    /// `portCooling` of it in the port while the air comes in, all of it in the cylinder once the intake has shut.
    public static func sweep(_ spec: EngineSpec, fuel: ChemFuel, speeds: [Double]) throws -> [EnginePoint] {
        // Below 1 kPa there is too little air to fill a cylinder: the stratosphere's top, or space.
        guard spec.intakePressure >= 1e3 else { throw EngineError.noAir }
        let run = try EngineRun(spec, fuel: fuel)
        let mode = try EngineBurnMode(spec, fuel: fuel)
        var stand: EngineStand
        if let intake = spec.intakeDucts, let exhaust = spec.exhaustDucts {
            stand = .waves(try EngineWaveRun(run, intake: intake, exhaust: exhaust, mode: mode))
        } else {
            guard spec.intakeDucts == nil, spec.exhaustDucts == nil else { throw EngineError.oneSidedDucts }
            stand = .plain(run, mode)
        }
        if spec.boost != nil, case .waves = stand { throw EngineError.boostedPipes }
        let valves = spec.valves
        // The charger's manifold, its temperature and the back pressure, carried from speed to speed.
        var charge = (manifold: spec.intakePressure, temperature: spec.intakeTemperature, back: spec.exhaustPressure)
        /// The bench at `rpm` on `stand`, charged when the engine has a charger.
        func measure(_ stand: inout EngineStand, _ rpm: Double) throws -> EnginePoint {
            guard let boost = spec.boost else { return try stand.point(rpm) }
            return try charged(&stand, rpm, boost: boost, spec: spec, from: &charge)
        }
        return try speeds.map { rpm in
            guard valves.intakeRange != nil || valves.exhaustRange != nil else { return try measure(&stand, rpm) }
            /// The bench at `rpm` with the cams turned `intake` and `exhaust` later, on a copy of `start`: the stand as it came to this
            /// speed for the cams as they are, then as it settled there, so that each turn tried starts from a cycle near its own.
            var start = stand
            func trial(_ intake: Double, _ exhaust: Double) throws -> (point: EnginePoint, stand: EngineStand) {
                var copy = start
                copy.retime(intake: intake, exhaust: exhaust)
                return (try measure(&copy, rpm), copy)
            }
            var best = try trial(valves.intakeShift, valves.exhaustShift)
            start = best.stand
            if let range = valves.intakeRange {
                let found = try bestTurn(in: range) { try trial($0, best.point.exhaustShift) }
                if found.point.torque > best.point.torque { best = found }
            }
            if let range = valves.exhaustRange {
                let found = try bestTurn(in: range) { try trial(best.point.intakeShift, $0) }
                if found.point.torque > best.point.torque { best = found }
            }
            stand = best.stand
            return best.point
        }
    }

    /// The bench at `rpm` charged by `boost`, from the manifold and back pressure in `charge`, which it leaves where they settled: the
    /// cycle is run at a manifold and back pressure, its flows and exhaust heat set the charger's balance, and the two pressures move
    /// half way toward it, until they move by under 0.01 %. The room is the spec's intake; the exhaust's pressure is the turbine's outlet.
    static func charged(
        _ stand: inout EngineStand, _ rpm: Double, boost: EngineBoost, spec: EngineSpec,
        from charge: inout (manifold: Double, temperature: Double, back: Double)
    ) throws -> EnginePoint {
        let room = (pressure: spec.intakePressure, temperature: spec.intakeTemperature)
        let air = try stand.run.fresh.withoutFuel().unburnt(room.temperature), share = stand.run.fresh.fuelShare
        let airGas = ((air.heatCapacity + air.gasConstant) / air.heatCapacity, air.gasConstant)
        let swept = spec.geometry.displacement * Double(spec.cylinders) * rpm / 120
        var point: EnginePoint?, (wastegate, drive) = (0.0, 0.0)
        for _ in 0..<60 {
            try stand.condition(intake: charge.manifold, temperature: charge.temperature, exhaust: charge.back)
            let found = try stand.point(rpm)
            point = found
            let flow = found.volumetricEfficiency * charge.manifold / (air.gasConstant * charge.temperature) * swept
            var next = charge
            switch boost {
            case .turbo(var turbo):
                if let choke = turbo.choke {
                    // A choke is a corrected flow: the room's air passes in proportion to its pressure over the root of its temperature.
                    let passed = choke * room.pressure / 1e5 * (298.15 / room.temperature).squareRoot()
                    turbo.boost = min(turbo.boost, charge.manifold * passed / flow)
                }
                let burnt = try stand.run.fresh.burnt(found.exhaustTemperature, pressure: charge.back)
                let balance = EngineCharging.balance(
                    turbo, air: flow, exhaust: flow / (1 - share), exhaustTemperature: found.exhaustTemperature, ambient: room, outlet: spec.exhaustPressure,
                    airGas: airGas, exhaustGas: ((burnt.heatCapacity + burnt.gasConstant) / burnt.heatCapacity, burnt.gasConstant))
                (next.manifold, next.temperature, next.back, wastegate) = (balance.manifold, balance.temperature, balance.backPressure, balance.wastegate)
            case .supercharger(let charger):
                // It moves its own volume of the room's air each turn; the manifold rises until the engine takes that, no higher than the
                // bypass lets it.
                let moved = charger.displacement * charger.ratio * rpm / 60 * charger.volumetricEfficiency * room.pressure / (air.gasConstant * room.temperature)
                let loss = (charger.intercooler?.loss ?? 0) * flow * flow
                next.manifold = min(charger.boost, charge.manifold * moved / flow)
                let pressed = EngineCharging.compress(
                    flow: flow, temperature: room.temperature, ratio: max(1, (next.manifold + loss) / room.pressure), efficiency: charger.efficiency, gas: airGas)
                next.temperature = pressed.temperature - (charger.intercooler?.effectiveness ?? 0) * (pressed.temperature - room.temperature)
                drive = pressed.power
            }
            let settled = abs(next.manifold - charge.manifold) < 1e-4 * charge.manifold && abs(next.back - charge.back) < 1e-4 * charge.back
                && abs(next.temperature - charge.temperature) < 0.01
            charge = (
                (charge.manifold + next.manifold) / 2, (charge.temperature + next.temperature) / 2, (charge.back + next.back) / 2
            )
            if settled { break }
        }
        guard var found = point else { throw EngineError.noTemperature }
        // The supercharger's drive comes off the crank.
        let omega = rpm * .pi / 30, fuel = found.specificConsumption * found.power
        found.torque -= drive / omega
        found.power -= drive
        found.bmep -= drive / swept
        (found.specificConsumption, found.efficiency) = (fuel / found.power, found.efficiency * (found.power / (found.power + drive)))
        (found.wastegate, found.chargerPower) = (wastegate, drive)
        return found
    }

    /// The turn of a cam within `range` that gives the most torque, by golden section to a degree: the better of the last two tried.
    static func bestTurn(
        in range: ClosedRange<Double>, _ trial: (Double) throws -> (point: EnginePoint, stand: EngineStand)
    ) rethrows -> (point: EnginePoint, stand: EngineStand) {
        let ratio = (5.0.squareRoot() - 1) / 2
        var (low, high) = (range.lowerBound, range.upperBound)
        var (left, right) = (high - ratio * (high - low), low + ratio * (high - low))
        var (atLeft, atRight) = (try trial(left), try trial(right))
        while high - low > Double.pi / 180 {
            if atLeft.point.torque < atRight.point.torque {
                (low, left, atLeft) = (left, right, atRight)
                right = low + ratio * (high - low)
                atRight = try trial(right)
            } else {
                (high, right, atRight) = (right, left, atLeft)
                left = high - ratio * (high - low)
                atLeft = try trial(left)
            }
        }
        return atLeft.point.torque >= atRight.point.torque ? atLeft : atRight
    }

    /// The octane number the engine sees of `fuel`; nil for hydrogen, which no octane number stops.
    static func knockOctane(of fuel: ChemFuel, k: Double) throws -> Double? {
        guard let ron = fuel.ratings.ron else {
            if fuel.mixture.parts.contains(where: { $0.substance.name == "H2" }) { return nil }
            throw EngineError.noOctane(fuel.name)
        }
        guard k != 0 else { return ron }
        guard let mon = fuel.ratings.mon else { throw EngineError.noMotorOctane(fuel.name) }
        return EngineKnock.octane(ron: ron, mon: mon, k: k)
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
}
