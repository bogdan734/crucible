import CrucibleChem
import Foundation

/// One engine on the bench, speed after speed: at each speed the cycle is run until the charge it traps settles, and that charge is
/// where the next speed starts.
struct EngineRun {
    var spec: EngineSpec
    let fresh: EngineMixture
    /// What comes in through the intake: the fresh mixture, or air alone when the fuel is injected into the cylinder.
    let breathing: EngineMixture
    /// J/kg the fuel takes to evaporate, and gives burnt.
    let evaporation: Double
    let heating: Double
    /// rad: where the intake shuts, before the firing top.
    var closing: Double { spec.valves.intakeClosing - 4 * .pi }
    var state: (mass: Double, temperature: Double, residual: Double)

    init(_ spec: EngineSpec, fuel: ChemFuel) throws {
        self.spec = spec
        fresh = try EngineMixture(fuel: fuel, lambda: spec.lambda, residual: 0, vapour: spec.intakeVapour)
        breathing = spec.delivery == .port ? fresh : fresh.withoutFuel()
        // A diesel's fuel arrives near the top: it does not cool the charge where the intake shuts, and its heat of evaporation, under
        // 1 % of its heat, is left out.
        evaporation = fuel.state == .liquid && spec.ignition == .spark ? try fuel.evaporationHeat() : 0
        heating = try fuel.lowerHeatingValue()
        let inlet = try fresh.unburnt(spec.intakeTemperature), closing = spec.valves.intakeClosing - 4 * .pi
        state = (
            0.9 * spec.intakePressure * spec.geometry.volume(at: closing) / (inlet.gasConstant * spec.intakeTemperature), spec.intakeTemperature + 20,
            0.05)
    }

    /// What the cylinder holds when the intake shuts: kg, K and the burnt share.
    typealias Charge = (mass: Double, temperature: Double, residual: Double)

    /// The closed part of `charge` from the intake's closing to `end` (the exhaust's opening when left out), by steps of `step` rad;
    /// with no combustion the charge is only compressed and expanded.
    func closedPart(
        _ combustion: EngineCombustion?, charge: Charge, rpm: Double, end: Double? = nil, step: Double = EngineBench.step
    ) throws -> EngineCycleResult {
        try EngineCycle.closed(
            geometry: spec.geometry, fluid: fresh.with(residual: charge.residual),
            charge: EngineCharge(mass: charge.mass, temperature: charge.temperature, angle: closing), opening: end ?? spec.valves.exhaustOpening,
            combustion: combustion, wallTemperature: spec.wallTemperature, rpm: rpm, step: step)
    }

    /// The cycle at `rpm` run until the charge it traps settles, its burn set from the charge as it stands by `combustion` (nil: it does
    /// not burn): its closed and open parts.
    mutating func settle(_ rpm: Double, _ combustion: (EngineRun) throws -> EngineCombustion?) throws -> (EngineCycleResult, EngineExchange.End) {
        var found: (EngineCycleResult, EngineExchange.End)?
        for _ in 0..<30 {
            let burn = try combustion(self)
            let cycle = try closedPart(burn, charge: state, rpm: rpm)
            let burnt = burn == nil ? state.residual : spec.combustionEfficiency + (1 - spec.combustionEfficiency) * state.residual
            let exchange = try EngineExchange.run(
                spec, fresh: breathing, mass: state.mass, temperature: cycle.temperatures[cycle.temperatures.count - 1],
                pressure: cycle.pressures[cycle.pressures.count - 1], burnt: burnt, rpm: rpm, step: EngineBench.step,
                evaporation: spec.delivery == .port ? spec.portCooling * fresh.fuelShare * evaporation : 0)
            let next = spec.delivery == .port ? (exchange.mass, exchange.temperature, exchange.burnt)
                : try EngineBench.injected(exchange, spec: spec, fresh: fresh, closing: closing, evaporation: evaporation)
            let settled = abs(next.0 - state.mass) < 1e-5 * state.mass && abs(next.1 - state.temperature) < 0.05 && abs(next.2 - state.residual) < 1e-5
            found = (cycle, exchange)
            state = next
            if settled { break }
        }
        guard let found else { throw EngineError.noTemperature }
        return found
    }

    /// The burn of a spark engine for `charge` at `rpm`: `best`, put back as far as it takes for the end gas not to knock at `octane` (no
    /// limit when nil, as for hydrogen); how far it was put back, whether knock set that, and a word when even the most it may be put back
    /// does not stop it.
    func sparkBurn(_ charge: Charge, rpm: Double, best: EngineCombustion, octane: Double?) throws -> (burn: EngineCombustion, retard: Double, limited: Bool, warning: String?) {
        /// The log of how much of its delay the end gas spends before a burn put back by `retard` has reached it: above 0 it knocks.
        /// Only the trace to the end of the burn counts, so it is run no further, by steps of a degree.
        func knock(_ retard: Double, octane: Double) throws -> Double {
            let later = EngineCombustion(start: best.start + retard, duration: best.duration, efficiency: best.efficiency)
            let end = min(later.start + later.duration, spec.valves.exhaustOpening)
            return log(try EngineKnock.integral(
                try closedPart(later, charge: charge, rpm: rpm, end: end, step: 2 * EngineBench.step), unburnt: fresh.with(residual: charge.residual),
                octane: octane, rpm: rpm, end: end))
        }
        guard let octane, case let early = try knock(0, octane: octane), early >= 0 else { return (best, 0, false, nil) }
        var retard = EngineBench.retardLimit, warning: String?
        let late = try knock(retard, octane: octane)
        if late >= 0 {
            warning = String(format: "it knocks even with the spark %.0f° after best torque: the fuel's octane number is too low for it", retard * 180 / .pi)
        } else {
            // The log falls nearly straight with the retard: false position, each try kept a quarter step inside the ends so that both of
            // them move.
            var (low, high, atLow, atHigh) = (0.0, retard, early, late)
            let step = EngineBench.retardStep
            while high - low > step {
                let tried = min(max(high - atHigh * (high - low) / (atHigh - atLow), low + step / 4), high - step / 4)
                let found = try knock(tried, octane: octane)
                if found >= 0 { (low, atLow) = (tried, found) } else { (high, atHigh) = (tried, found) }
            }
            retard = high
        }
        return (EngineCombustion(start: best.start + retard, duration: best.duration, efficiency: best.efficiency), retard, true, warning)
    }

    /// The burn of a compression-ignition engine for `charge` at `rpm` on a fuel of `cetane`: the charge at the start of injection,
    /// compressed and not yet burning, sets the delay to ignition; the fuel mixed in that delay burns at once and the rest over the burn
    /// duration. Nil when the fuel would light past 60° after the top: a misfire. The delay is infinite when the charge never reaches the
    /// pressure it needs.
    func compressionBurn(_ charge: Charge, rpm: Double, cetane: Double) throws -> (burn: EngineCombustion?, delay: Double) {
        let injection = -spec.injectionTiming, omega = rpm * .pi / 30
        let compressed = try closedPart(nil, charge: charge, rpm: rpm, end: injection)
        let delay = EngineDiesel.delay(
            cetane: cetane, pressure: compressed.pressures[compressed.pressures.count - 1],
            temperature: compressed.temperatures[compressed.temperatures.count - 1], meanPistonSpeed: spec.geometry.meanPistonSpeed(rpm: rpm))
        guard injection + delay <= EngineDiesel.latestIgnition else { return (nil, delay) }
        let burn = EngineCombustion(
            start: injection + delay, duration: spec.burnDuration, efficiency: spec.combustionEfficiency,
            premixedShare: EngineDiesel.premixedShare(phi: 1 / spec.lambda, delay: delay / omega), premixedDuration: EngineDiesel.premixedDuration)
        return (burn, delay)
    }

    /// A word for a diesel that misfires after `delay` rad from its injection; nil when it lights in time.
    func misfire(_ delay: Double) -> String? {
        let ignition = -spec.injectionTiming + delay
        guard ignition > EngineDiesel.latestIgnition else { return nil }
        return delay.isFinite
            ? String(format: "it misfires: the fuel would light %.0f° after the top, past the %.0f° where it still could work", ignition * 180 / .pi, EngineDiesel.latestIgnition * 180 / .pi)
            : "it misfires: the charge is pressed to no more than 12.4 bar by the start of injection, too little for the fuel to light"
    }

    /// A spark engine at `rpm`: the spark at `best`, put back as far as it takes for the end gas not to knock at `octane`.
    mutating func spark(_ rpm: Double, best: EngineCombustion, octane: Double?, warnings given: [String]) throws -> EnginePoint {
        var warnings = given
        var (closed, open) = try settle(rpm) { _ in best }
        let found = try sparkBurn(state, rpm: rpm, best: best, octane: octane)
        var cost = 0.0
        if found.limited {
            (closed, open) = try settle(rpm) { _ in found.burn }
            cost = try knockCost(state, rpm: rpm, best: best, against: closed)
        }
        if let warning = found.warning { warnings.append(warning) }
        if octane == nil {
            warnings.append("hydrogen has no octane number to stop at: any hot spot lights it, so pre-ignition and backfire are its limits, not knock")
        }
        return point(rpm, closed: closed, open: open, duration: best.duration, delay: 0, knock: (found.retard, found.limited, cost, warnings))
    }

    /// N·m the engine loses when each cylinder's `charge`, whose closed part is `closed` with its spark put back, does not burn at
    /// `best` instead: the work it would gain less the friction its higher peak pressure would add.
    func knockCost(_ charge: Charge, rpm: Double, best: EngineCombustion, against closed: EngineCycleResult) throws -> Double {
        let atBest = try closedPart(best, charge: charge, rpm: rpm)
        let gained = atBest.work - closed.work - (friction(atBest.peakPressure, rpm: rpm) - friction(closed.peakPressure, rpm: rpm)) * spec.geometry.displacement
        return gained * Double(spec.cylinders) / (4 * .pi)
    }

    /// The friction mean pressure at `rpm` with the cylinder pressure peaking at `peak` Pa.
    func friction(_ peak: Double, rpm: Double) -> Double {
        spec.frictionScale
            * EngineFriction.meanPressure(peakPressure: peak, meanPistonSpeed: spec.geometry.meanPistonSpeed(rpm: rpm), oil: spec.oil, temperature: spec.oilTemperature)
    }

    /// A compression-ignition engine at `rpm` on a fuel of `cetane`.
    mutating func compression(_ rpm: Double, cetane: Double) throws -> EnginePoint {
        var delay = 0.0
        let (closed, open) = try settle(rpm) { run in
            let found = try run.compressionBurn(run.state, rpm: rpm, cetane: cetane)
            delay = found.delay
            return found.burn
        }
        return point(rpm, closed: closed, open: open, duration: spec.burnDuration, delay: delay.isFinite ? delay : 0, knock: (0, false, 0, misfire(delay).map { [$0] } ?? []))
    }

    /// What the bench reads at `rpm` from the settled cycle of `closed` and `open`.
    private func point(
        _ rpm: Double, closed: EngineCycleResult, open: EngineExchange.End, duration: Double, delay: Double,
        knock: (retard: Double, limited: Bool, cost: Double, warnings: [String])
    ) -> EnginePoint {
        let sum = EngineCycleSum(closed: closed, open: open, trapped: state.mass * (1 - state.residual), residual: state.residual)
        return point(rpm, sum: sum, duration: duration, delay: delay, knock: knock)
    }

    /// What the bench reads at `rpm` from one cylinder's cycle as `sum` gives it.
    func point(_ rpm: Double, sum: EngineCycleSum, duration: Double, delay: Double, knock: (retard: Double, limited: Bool, cost: Double, warnings: [String])) -> EnginePoint {
        let swept = spec.geometry.displacement, speed = spec.geometry.meanPistonSpeed(rpm: rpm), fuelShare = fresh.fuelShare
        let imep = sum.work / swept
        let fmep = friction(sum.peakPressure, rpm: rpm)
        let bmep = imep - fmep
        let torque = bmep * swept * Double(spec.cylinders) / (4 * .pi)
        let power = torque * rpm * .pi / 30
        let fuelFlow = sum.trapped * fuelShare * Double(spec.cylinders) * rpm / 120
        let air = sum.trapped * (1 - fuelShare)
        let airDensity = spec.intakePressure * ChemAir.molarMass(vapour: spec.intakeVapour) / (NASA7.gasConstant * spec.intakeTemperature)
        var warnings = knock.warnings
        if speed > EngineBench.pistonSpeedLimit {
            warnings.append(String(format: "mean piston speed %.1f m/s is above the %.0f m/s production engines keep under", speed, EngineBench.pistonSpeedLimit))
        }
        if sum.peakPressure > spec.pressureLimit {
            warnings.append(String(format: "peak pressure %.0f bar is above the %.0f bar the cylinder is built for", sum.peakPressure / 1e5, spec.pressureLimit / 1e5))
        }
        return EnginePoint(
            rpm: rpm, torque: torque, power: power, specificConsumption: fuelFlow / power, imep: imep, pumping: sum.pumping / swept, fmep: fmep,
            bmep: bmep, efficiency: power / (fuelFlow * heating), peakPressure: sum.peakPressure, peakAngle: sum.peakAngle,
            volumetricEfficiency: air / (airDensity * swept), residual: sum.residual, gasFilm: sum.filmIntegral / (4 * .pi),
            gasTemperature: sum.filmTemperatureIntegral / sum.filmIntegral, burnDuration: duration, ignitionDelay: delay, pressureRise: sum.pressureRise,
            sparkRetard: knock.retard, knockLimited: knock.limited, knockCost: knock.cost, intakeShift: spec.valves.intakeShift, exhaustShift: spec.valves.exhaustShift,
            exhaustTemperature: sum.exhaustTemperature, heatToWalls: sum.heatLoss * Double(spec.cylinders) * rpm / 120, boostPressure: spec.intakePressure, backPressure: spec.exhaustPressure, wastegate: 0,
            chargerPower: 0, warnings: warnings)
    }
}

/// What one cylinder's cycle gave, as the bench reads it: J over the four strokes and over the exhaust and intake strokes alone, the peak
/// pressure, Pa, and its angle, the integrals of the gas film over the cycle, the steepest rise of pressure, Pa per rad, and the fresh
/// charge it trapped, kg, with the burnt share beside it.
struct EngineCycleSum {
    var work: Double
    var pumping: Double
    var peakPressure: Double
    var peakAngle: Double
    var filmIntegral: Double
    var filmTemperatureIntegral: Double
    var pressureRise: Double
    var trapped: Double
    var residual: Double
    /// K: the gas that left through the exhaust, weighed by its mass.
    var exhaustTemperature: Double
    /// J the gas lost to the walls over the whole cycle.
    var heatLoss: Double

    init(
        work: Double, pumping: Double, peakPressure: Double, peakAngle: Double, filmIntegral: Double, filmTemperatureIntegral: Double,
        pressureRise: Double, trapped: Double, residual: Double, exhaustTemperature: Double, heatLoss: Double
    ) {
        (self.work, self.pumping, self.peakPressure, self.peakAngle) = (work, pumping, peakPressure, peakAngle)
        (self.filmIntegral, self.filmTemperatureIntegral, self.pressureRise, self.trapped, self.residual) = (
            filmIntegral, filmTemperatureIntegral, pressureRise, trapped, residual
        )
        (self.exhaustTemperature, self.heatLoss) = (exhaustTemperature, heatLoss)
    }

    init(closed: EngineCycleResult, open: EngineExchange.End, trapped: Double, residual: Double) {
        self.init(
            work: closed.work + open.work, pumping: open.pumping, peakPressure: closed.peakPressure, peakAngle: closed.peakAngle,
            filmIntegral: closed.filmIntegral + open.filmIntegral, filmTemperatureIntegral: closed.filmTemperatureIntegral + open.filmTemperatureIntegral,
            pressureRise: EngineCycleSum.steepest(closed), trapped: trapped, residual: residual, exhaustTemperature: open.exhaustTemperature,
            heatLoss: closed.heatLoss + open.heatLoss)
    }

    /// Pa per rad: the steepest rise of pressure along `closed`.
    static func steepest(_ closed: EngineCycleResult) -> Double {
        var rise = 0.0
        for index in closed.pressures.indices.dropFirst() {
            let climb: Double = closed.pressures[index] - closed.pressures[index - 1], span: Double = closed.angles[index] - closed.angles[index - 1]
            rise = max(rise, climb / span)
        }
        return rise
    }
}

/// How each cycle's burn is set: by a spark at best torque, put back where the end gas would knock, or by compression after the delay of
/// a fuel of a cetane number.
enum EngineBurnMode {
    case spark(best: EngineCombustion, octane: Double?, warnings: [String])
    case compression(cetane: Double)

    init(_ spec: EngineSpec, fuel: ChemFuel) throws {
        switch spec.ignition {
        case .spark:
            // The burn fitted on petrol at λ 1, stretched or shortened by the fuel's flame speed at this mixture; Wiebe's half-burnt
            // point, as a share of it, 8° after the top.
            let flame = try EngineFlame.duration(spec.burnDuration, fuel: fuel, phi: 1 / spec.lambda)
            let duration = flame ?? spec.burnDuration
            let half = pow(-log(1 - 0.5 * (1 - exp(-5))) / 5, 1.0 / 3)
            let best = EngineCombustion(start: 8 * .pi / 180 - half * duration, duration: duration, efficiency: spec.combustionEfficiency)
            let slow = flame == nil ? ["no flame speed is known here for \(fuel.name): it burns over the duration fitted on petrol"] : []
            self = .spark(best: best, octane: try EngineBench.knockOctane(of: fuel, k: spec.knockK), warnings: slow)
        case .compression:
            guard spec.delivery == .direct else { throw EngineError.portedCompression }
            guard let cetane = fuel.ratings.cetane else { throw EngineError.noCetane(fuel.name) }
            self = .compression(cetane: cetane)
        }
    }
}

/// The bench as it goes from speed to speed: the plain one, breathing from and into constant pressures, or the one with pipes.
enum EngineStand {
    case plain(EngineRun, EngineBurnMode)
    case waves(EngineWaveRun)

    mutating func point(_ rpm: Double) throws -> EnginePoint {
        switch self {
        case .plain(var run, let mode):
            let point: EnginePoint
            switch mode {
            case let .spark(best, octane, warnings): point = try run.spark(rpm, best: best, octane: octane, warnings: warnings)
            case let .compression(cetane): point = try run.compression(rpm, cetane: cetane)
            }
            self = .plain(run, mode)
            return point
        case .waves(var waves):
            let point = try waves.point(rpm)
            self = .waves(waves)
            return point
        }
    }

    /// Sets the pressure and temperature the plain bench breathes from and the pressure it breathes into: a charger's manifold and back
    /// pressure. The bench with pipes is not charged.
    mutating func condition(intake: Double, temperature: Double, exhaust: Double) throws {
        guard case .plain(var run, let mode) = self else { throw EngineError.boostedPipes }
        (run.spec.intakePressure, run.spec.intakeTemperature, run.spec.exhaustPressure) = (intake, temperature, exhaust)
        self = .plain(run, mode)
    }

    /// The mixture of the bench: what the charger and the turbine pass.
    var run: EngineRun {
        switch self {
        case .plain(let run, _): run
        case .waves(let waves): waves.engine
        }
    }

    /// Turns the cams to `intake` and `exhaust` rad later than their timing.
    mutating func retime(intake: Double, exhaust: Double) {
        switch self {
        case .plain(var run, let mode):
            (run.spec.valves.intakeShift, run.spec.valves.exhaustShift) = (intake, exhaust)
            self = .plain(run, mode)
        case .waves(var waves):
            waves.retime(intake: intake, exhaust: exhaust)
            self = .waves(waves)
        }
    }
}
