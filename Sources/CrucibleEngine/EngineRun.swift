import CrucibleChem
import Foundation

/// One engine on the bench, speed after speed: at each speed the cycle is run until the charge it traps settles, and that charge is
/// where the next speed starts.
struct EngineRun {
    let spec: EngineSpec
    let fresh: EngineMixture
    /// What comes in through the intake: the fresh mixture, or air alone when the fuel is injected into the cylinder.
    let breathing: EngineMixture
    /// J/kg the fuel takes to evaporate, and gives burnt.
    let evaporation: Double
    let heating: Double
    /// rad: where the intake shuts, before the firing top.
    let closing: Double
    var state: (mass: Double, temperature: Double, residual: Double)

    init(_ spec: EngineSpec, fuel: ChemFuel) throws {
        self.spec = spec
        fresh = try EngineMixture(fuel: fuel, lambda: spec.lambda, residual: 0)
        breathing = spec.delivery == .port ? fresh : fresh.withoutFuel()
        // A diesel's fuel arrives near the top: it does not cool the charge where the intake shuts, and its heat of evaporation, under
        // 1 % of its heat, is left out.
        evaporation = fuel.state == .liquid && spec.ignition == .spark ? try fuel.evaporationHeat() : 0
        heating = try fuel.lowerHeatingValue()
        closing = spec.valves.intakeClosing - 4 * .pi
        let inlet = try fresh.unburnt(spec.intakeTemperature)
        state = (
            0.9 * spec.intakePressure * spec.geometry.volume(at: closing) / (inlet.gasConstant * spec.intakeTemperature), spec.intakeTemperature + 20,
            0.05)
    }

    /// The closed part from the intake's closing to `end` (the exhaust's opening when left out), by steps of `step` rad; with no
    /// combustion the charge is only compressed and expanded.
    func closedPart(_ combustion: EngineCombustion?, rpm: Double, end: Double? = nil, step: Double = EngineBench.step) throws -> EngineCycleResult {
        try EngineCycle.closed(
            geometry: spec.geometry, fluid: fresh.with(residual: state.residual),
            charge: EngineCharge(mass: state.mass, temperature: state.temperature, angle: closing), opening: end ?? spec.valves.exhaustOpening,
            combustion: combustion, wallTemperature: spec.wallTemperature, rpm: rpm, step: step)
    }

    /// The cycle at `rpm` run until the charge it traps settles, its burn set from the charge as it stands by `combustion` (nil: it does
    /// not burn): its closed and open parts.
    mutating func settle(_ rpm: Double, _ combustion: (EngineRun) throws -> EngineCombustion?) throws -> (EngineCycleResult, EngineExchange.End) {
        var found: (EngineCycleResult, EngineExchange.End)?
        for _ in 0..<30 {
            let burn = try combustion(self)
            let cycle = try closedPart(burn, rpm: rpm)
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

    /// A spark engine at `rpm`: the spark at `best`, put back as far as it takes for the end gas not to knock at `octane` (no limit
    /// when nil, as for hydrogen).
    mutating func spark(_ rpm: Double, best: EngineCombustion, octane: Double?, warnings given: [String]) throws -> EnginePoint {
        /// The log of how much of its delay the end gas spends before a burn put back by `retard` has reached it: above 0 it knocks.
        /// Only the trace to the end of the burn counts, so it is run no further, by steps of a degree.
        func knock(_ retard: Double, octane: Double) throws -> Double {
            let later = EngineCombustion(start: best.start + retard, duration: best.duration, efficiency: best.efficiency)
            let end = min(later.start + later.duration, spec.valves.exhaustOpening)
            return log(try EngineKnock.integral(
                try closedPart(later, rpm: rpm, end: end, step: 2 * EngineBench.step), unburnt: fresh.with(residual: state.residual), octane: octane,
                rpm: rpm, end: end))
        }
        var (retard, limited, warnings) = (0.0, false, given)
        var (closed, open) = try settle(rpm) { _ in best }
        if let octane, case let early = try knock(0, octane: octane), early >= 0 {
            limited = true
            let late = try knock(EngineBench.retardLimit, octane: octane)
            if late >= 0 {
                retard = EngineBench.retardLimit
                warnings.append(
                    String(format: "it knocks even with the spark %.0f° after best torque: the fuel's octane number is too low for it", retard * 180 / .pi))
            } else {
                // The log falls nearly straight with the retard: false position, each try kept a quarter step inside the ends so that both
                // of them move.
                var (low, high, atLow, atHigh) = (0.0, EngineBench.retardLimit, early, late)
                let step = EngineBench.retardStep
                while high - low > step {
                    let tried = min(max(high - atHigh * (high - low) / (atHigh - atLow), low + step / 4), high - step / 4)
                    let found = try knock(tried, octane: octane)
                    if found >= 0 { (low, atLow) = (tried, found) } else { (high, atHigh) = (tried, found) }
                }
                retard = high
            }
            let later = EngineCombustion(start: best.start + retard, duration: best.duration, efficiency: best.efficiency)
            (closed, open) = try settle(rpm) { _ in later }
        }
        if octane == nil {
            warnings.append("hydrogen has no octane number to stop at: any hot spot lights it, so pre-ignition and backfire are its limits, not knock")
        }
        return point(rpm, closed: closed, open: open, duration: best.duration, delay: 0, knock: (retard, limited, warnings))
    }

    /// A compression-ignition engine at `rpm` on a fuel of `cetane`: the charge at the start of injection, compressed and not yet
    /// burning, sets the delay to ignition; the fuel mixed in that delay burns at once and the rest over the burn duration. Fuel that
    /// would light past 60° after the top misfires.
    mutating func compression(_ rpm: Double, cetane: Double) throws -> EnginePoint {
        let injection = -spec.injectionTiming, speed = spec.geometry.meanPistonSpeed(rpm: rpm), omega = rpm * .pi / 30
        var delay = 0.0
        let (closed, open) = try settle(rpm) { run in
            let compressed = try run.closedPart(nil, rpm: rpm, end: injection)
            delay = EngineDiesel.delay(
                cetane: cetane, pressure: compressed.pressures[compressed.pressures.count - 1],
                temperature: compressed.temperatures[compressed.temperatures.count - 1], meanPistonSpeed: speed)
            guard injection + delay <= EngineDiesel.latestIgnition else { return nil }
            return EngineCombustion(
                start: injection + delay, duration: run.spec.burnDuration, efficiency: run.spec.combustionEfficiency,
                premixedShare: EngineDiesel.premixedShare(phi: 1 / run.spec.lambda, delay: delay / omega), premixedDuration: EngineDiesel.premixedDuration)
        }
        var warnings: [String] = []
        if injection + delay > EngineDiesel.latestIgnition {
            warnings.append(
                delay.isFinite
                    ? String(format: "it misfires: the fuel would light %.0f° after the top, past the %.0f° where it still could work", (injection + delay) * 180 / .pi, EngineDiesel.latestIgnition * 180 / .pi)
                    : "it misfires: the charge is pressed to no more than 12.4 bar by the start of injection, too little for the fuel to light")
        }
        return point(rpm, closed: closed, open: open, duration: spec.burnDuration, delay: delay.isFinite ? delay : 0, knock: (0, false, warnings))
    }

    /// What the bench reads at `rpm` from the settled cycle.
    private func point(
        _ rpm: Double, closed: EngineCycleResult, open: EngineExchange.End, duration: Double, delay: Double,
        knock: (retard: Double, limited: Bool, warnings: [String])
    ) -> EnginePoint {
        let swept = spec.geometry.displacement, speed = spec.geometry.meanPistonSpeed(rpm: rpm)
        let trapped = state.mass * (1 - state.residual), fuelShare = fresh.fuelShare
        let imep = (closed.work + open.work) / swept
        let fmep = spec.frictionScale
            * EngineFriction.meanPressure(peakPressure: closed.peakPressure, meanPistonSpeed: speed, oil: spec.oil, temperature: spec.oilTemperature)
        let bmep = imep - fmep
        let torque = bmep * swept * Double(spec.cylinders) / (4 * .pi)
        let power = torque * rpm * .pi / 30
        let fuelFlow = trapped * fuelShare * Double(spec.cylinders) * rpm / 120
        let air = trapped * (1 - fuelShare), airDensity = spec.intakePressure / (ChemAirConstant.value * spec.intakeTemperature)
        var rise = 0.0
        for index in closed.pressures.indices.dropFirst() {
            let climb: Double = closed.pressures[index] - closed.pressures[index - 1], span: Double = closed.angles[index] - closed.angles[index - 1]
            rise = max(rise, climb / span)
        }
        var warnings = knock.warnings
        if speed > EngineBench.pistonSpeedLimit {
            warnings.append(String(format: "mean piston speed %.1f m/s is above the %.0f m/s production engines keep under", speed, EngineBench.pistonSpeedLimit))
        }
        if closed.peakPressure > spec.pressureLimit {
            warnings.append(String(format: "peak pressure %.0f bar is above the %.0f bar the cylinder is built for", closed.peakPressure / 1e5, spec.pressureLimit / 1e5))
        }
        return EnginePoint(
            rpm: rpm, torque: torque, power: power, specificConsumption: fuelFlow / power, imep: imep, pumping: open.pumping / swept, fmep: fmep,
            bmep: bmep, efficiency: power / (fuelFlow * heating), peakPressure: closed.peakPressure, peakAngle: closed.peakAngle,
            volumetricEfficiency: air / (airDensity * swept), residual: state.residual, gasFilm: (closed.filmIntegral + open.filmIntegral) / (4 * .pi),
            gasTemperature: (closed.filmTemperatureIntegral + open.filmTemperatureIntegral) / (closed.filmIntegral + open.filmIntegral),
            burnDuration: duration, ignitionDelay: delay, pressureRise: rise, sparkRetard: knock.retard, knockLimited: knock.limited, warnings: warnings)
    }
}
