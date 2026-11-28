import CrucibleChem
import Foundation

/// An engine whose cylinders breathe through pipes: the room, the intake pipe, the plenum and each cylinder's runner on one side; each
/// cylinder's exhaust runner, the collector, the tail pipe and the room on the other. While a valve is open the cylinder steps with the
/// pipes, its valves openings to the end cells of its runners; when its intake shuts its closed part is worked out at once, burn and all,
/// and it waits for its exhaust to open. The cylinders fire evenly through 720°. Each speed runs whole cycles until the charges trapped
/// are within 0.3 % of where they are heading, and starts from where the last one settled.
struct EngineWaveRun {
    private var run: EngineRun
    private let mode: EngineBurnMode
    private let gas: EngineGas
    private var network: EngineNetwork
    private var cylinders: [Cylinder]
    private let intakeRunners: [Int]
    private let exhaustRunners: [Int]
    /// The crank of cylinder 0, rad, from its firing top.
    private var angle = 0.0

    /// The finest the crank turns in one step, rad, so that the valves' events are met within half a degree.
    private static let largestTurn = 0.5 * Double.pi / 180

    private struct Cylinder {
        /// rad its firing top comes after cylinder 0's.
        let offset: Double
        var open: Bool
        /// While a valve is open: its internal energy, J, mass and burnt mass, kg, and the temperature and pressure last solved.
        var energy = 0.0
        var mass = 0.0
        var burntMass = 0.0
        var temperature = 0.0
        var pressure = 0.0
        /// The charge trapped at its last closing and the closed part that followed, with the burnt share it ends with.
        var charge: EngineRun.Charge?
        var closed: EngineCycleResult?
        var burntAtOpening = 0.0
        var burn = Burn()
        /// What the open part under way has gathered: work, J, over all of it and over the exhaust and intake strokes, ∫h dθ, ∫h T dθ, and
        /// the heat lost to the walls, J.
        var work = 0.0
        var heat = 0.0
        var pumping = 0.0
        var film = 0.0
        var filmTemperature = 0.0
        /// kg that left through the exhaust in the open part, and that times its temperature.
        var outflow = 0.0
        var outflowHeat = 0.0
        /// The last whole cycle, its burn, the charge it trapped and its closed part.
        var finished: (sum: EngineCycleSum, burn: Burn, charge: EngineRun.Charge, closed: EngineCycleResult)?
    }

    private struct Burn {
        var retard = 0.0
        var limited = false
        var delay = 0.0
        var warning: String?
    }

    init(_ run: EngineRun, intake: EngineDucts, exhaust: EngineDucts, mode: EngineBurnMode) throws {
        let spec = run.spec, count = spec.cylinders
        self.run = run
        self.mode = mode
        let air = try run.breathing.unburnt(spec.intakeTemperature)
        let burnt = try run.fresh.burnt(900, pressure: 1e5)
        let gas = EngineGas(
            fresh: ((air.heatCapacity + air.gasConstant) / air.heatCapacity, air.gasConstant),
            burnt: ((burnt.heatCapacity + burnt.gasConstant) / burnt.heatCapacity, burnt.gasConstant))
        self.gas = gas
        func pipe(_ length: Double, _ diameter: Double, _ ducts: EngineDucts, pressure: Double, temperature: Double, burnt: Double) -> EnginePipeFlow {
            let shape = EnginePipe(
                length: length, diameterIn: diameter, diameterOut: diameter, cells: EngineDucts.cells(length), wallTemperature: ducts.wallTemperature)
            return EnginePipeFlow(pipe: shape, gas: gas) { _ in (pressure, temperature, 0, burnt) }
        }
        let fresh = (spec.intakePressure, spec.intakeTemperature, 0.0), spent = (spec.exhaustPressure, 800.0, 1.0)
        var pipes = [pipe(intake.pipeLength, intake.pipeDiameter, intake, pressure: fresh.0, temperature: fresh.1, burnt: fresh.2)]
        pipes += (0..<count).map { _ in pipe(intake.runnerLength, intake.runnerDiameter, intake, pressure: fresh.0, temperature: fresh.1, burnt: fresh.2) }
        pipes.append(pipe(exhaust.pipeLength, exhaust.pipeDiameter, exhaust, pressure: spent.0, temperature: spent.1, burnt: spent.2))
        pipes += (0..<count).map { _ in pipe(exhaust.runnerLength, exhaust.runnerDiameter, exhaust, pressure: spent.0, temperature: spent.1, burnt: spent.2) }
        intakeRunners = Array(1...count)
        exhaustRunners = Array((count + 2)...(2 * count + 1))
        let volumes = [
            EngineVolume.room(pressure: fresh.0, temperature: fresh.1, gas: gas), EngineVolume(volume: intake.volume, pressure: fresh.0, temperature: fresh.1, gas: gas),
            EngineVolume(volume: exhaust.volume, pressure: spent.0, temperature: spent.1, burnt: 1, gas: gas), EngineVolume.room(pressure: spent.0, temperature: 300, gas: gas),
        ]
        var links: [EngineNetwork.Link] = [.init(pipe: 0, end: .start, volume: 0, opening: .open), .init(pipe: 0, end: .end, volume: 1, opening: .open)]
        links += intakeRunners.map { .init(pipe: $0, end: .start, volume: 1, opening: .open) }
        links += [.init(pipe: count + 1, end: .start, volume: 2, opening: .open), .init(pipe: count + 1, end: .end, volume: 3, opening: .open)]
        links += exhaustRunners.map { .init(pipe: $0, end: .end, volume: 2, opening: .open) }
        network = EngineNetwork(pipes: pipes, volumes: volumes, links: links)
        cylinders = (0..<count).map { Cylinder(offset: 4 * .pi * Double($0) / Double(count), open: false) }
        for index in cylinders.indices { try start(index) }
    }

    /// Turns the cams to `intake` and `exhaust` rad later than their timing.
    mutating func retime(intake: Double, exhaust: Double) { (run.spec.valves.intakeShift, run.spec.valves.exhaustShift) = (intake, exhaust) }

    /// The cylinders' physics, as the plain bench has it.
    var engine: EngineRun { run }

    /// The crank angle of a cylinder at the global `angle`, within its cycle from the intake's closing.
    private func local(_ index: Int, at angle: Double) -> Double {
        let start = run.closing, turned = (angle - cylinders[index].offset - start).truncatingRemainder(dividingBy: 4 * .pi)
        return start + (turned < 0 ? turned + 4 * .pi : turned)
    }

    /// A cylinder's first state: shut with a charge guessed as the bench guesses one, or open with the plenum's gas at 400 K.
    private mutating func start(_ index: Int) throws {
        let spec = run.spec, at = local(index, at: angle)
        if at < spec.valves.exhaustOpening {
            try close(index, charge: run.state, rpm: 3000)
            return
        }
        let volume = spec.geometry.volume(at: at), temperature = 400.0, share = 0.1
        let unburnt = try run.breathing.unburnt(temperature), burnt = try run.breathing.burnt(temperature, pressure: spec.intakePressure)
        let constant = (1 - share) * unburnt.gasConstant + share * burnt.gasConstant
        let mass = spec.intakePressure * volume / (constant * temperature)
        cylinders[index].open = true
        (cylinders[index].mass, cylinders[index].burntMass) = (mass, mass * share)
        cylinders[index].energy = mass * ((1 - share) * unburnt.energy + share * burnt.energy)
        (cylinders[index].temperature, cylinders[index].pressure) = (temperature, spec.intakePressure)
    }

    /// Shuts a cylinder's intake on `charge`: its burn is set and its closed part worked out; the cycle that ends here is recorded.
    private mutating func close(_ index: Int, charge: EngineRun.Charge, rpm: Double) throws {
        let spec = run.spec
        var burn = Burn(), combustion: EngineCombustion?
        switch mode {
        case let .spark(best, octane, _):
            let found = try run.sparkBurn(charge, rpm: rpm, best: best, octane: octane)
            (combustion, burn.retard, burn.limited, burn.warning) = (found.burn, found.retard, found.limited, found.warning)
        case let .compression(cetane):
            let found = try run.compressionBurn(charge, rpm: rpm, cetane: cetane)
            (combustion, burn.delay, burn.warning) = (found.burn, found.delay.isFinite ? found.delay : 0, run.misfire(found.delay))
        }
        let closed = try run.closedPart(combustion, charge: charge, rpm: rpm)
        var cylinder = cylinders[index]
        if let ended = cylinder.closed, let trapped = cylinder.charge {
            cylinder.finished = (
                EngineCycleSum(
                    work: ended.work + cylinder.work, pumping: cylinder.pumping, peakPressure: ended.peakPressure, peakAngle: ended.peakAngle,
                    filmIntegral: ended.filmIntegral + cylinder.film, filmTemperatureIntegral: ended.filmTemperatureIntegral + cylinder.filmTemperature,
                    pressureRise: EngineCycleSum.steepest(ended), trapped: trapped.mass * (1 - trapped.residual), residual: trapped.residual,
                    exhaustTemperature: cylinder.outflow > 0 ? cylinder.outflowHeat / cylinder.outflow : ended.temperatures[ended.temperatures.count - 1],
                    heatLoss: ended.heatLoss + cylinder.heat),
                cylinder.burn, trapped, ended
            )
        }
        (cylinder.work, cylinder.pumping, cylinder.film, cylinder.filmTemperature, cylinder.outflow, cylinder.outflowHeat) = (0, 0, 0, 0, 0, 0)
        cylinder.heat = 0
        (cylinder.charge, cylinder.closed, cylinder.burn, cylinder.open) = (charge, closed, burn, false)
        cylinder.burntAtOpening = combustion == nil ? charge.residual : spec.combustionEfficiency + (1 - spec.combustionEfficiency) * charge.residual
        cylinders[index] = cylinder
    }

    /// Opens a cylinder's exhaust: it takes up the state its closed part ended in.
    private mutating func open(_ index: Int) throws {
        guard let closed = cylinders[index].closed, let charge = cylinders[index].charge else { return }
        let temperature = closed.temperatures[closed.temperatures.count - 1], pressure = closed.pressures[closed.pressures.count - 1]
        let share = cylinders[index].burntAtOpening
        let unburnt = try run.breathing.unburnt(temperature), burnt = try run.breathing.burnt(temperature, pressure: pressure)
        cylinders[index].open = true
        (cylinders[index].mass, cylinders[index].burntMass) = (charge.mass, charge.mass * share)
        cylinders[index].energy = charge.mass * ((1 - share) * unburnt.energy + share * burnt.energy)
        (cylinders[index].temperature, cylinders[index].pressure) = (temperature, pressure)
    }

    /// J/kg the cylinder's model gives gas of burnt share `burnt` at `temperature` and `pressure`, the heats of formation counted.
    private func enthalpy(_ temperature: Double, burnt: Double, pressure: Double) throws -> Double {
        let unburnt = try run.breathing.unburnt(temperature), spent = try run.breathing.burnt(temperature, pressure: pressure)
        return (1 - burnt) * (unburnt.energy + unburnt.gasConstant * temperature) + burnt * (spent.energy + spent.gasConstant * temperature)
    }

    /// Steps an open cylinder through `turn` rad of crank in `dt` s from its angle `at`, its valves' faces added to `faces`.
    private mutating func step(
        _ index: Int, at: Double, turn: Double, dt: Double, rpm: Double, faces: inout [(pipe: Int, end: EngineNetwork.End, face: EnginePipeFlow.Face)]
    ) throws {
        let spec = run.spec, geometry = spec.geometry
        var cylinder = cylinders[index]
        let volume = geometry.volume(at: at), share = min(1, max(0, cylinder.burntMass / cylinder.mass))
        (cylinder.temperature, cylinder.pressure) = try EngineCycle.temperatureHolding(
            cylinder.energy, mass: cylinder.mass, burnt: share, volume: volume, fluid: run.breathing, from: (cylinder.temperature, cylinder.pressure))
        let (temperature, pressure) = (cylinder.temperature, cylinder.pressure)
        let unburnt = try run.breathing.unburnt(temperature), burnt = try run.breathing.burnt(temperature, pressure: pressure)
        let constant = (1 - share) * unburnt.gasConstant + share * burnt.gasConstant
        let heat = (1 - share) * unburnt.heatCapacity + share * burnt.heatCapacity
        let leaving = (1 - share) * unburnt.energy + share * burnt.energy + constant * temperature
        let outside = EngineOutside(pressure: pressure, temperature: temperature, burnt: share, gamma: (heat + constant) / heat, constant: constant)
        let cooling = spec.delivery == .port ? spec.portCooling * run.fresh.fuelShare * run.evaporation : 0
        var (gain, added, addedBurnt) = (0.0, 0.0, 0.0)
        /// What a face brings into the cylinder, `inward` +1 when its flow along the pipe runs into the cylinder.
        func take(_ face: EnginePipeFlow.Face, inward: Double) throws {
            let flow = inward * face.mass
            if flow > 0 {
                let burntShare = face.burnt / face.mass, mixed = gas.mixed(burntShare)
                let stagnation = face.energy / face.mass / (mixed.gamma * mixed.constant / (mixed.gamma - 1))
                gain += flow * (try enthalpy(stagnation, burnt: burntShare, pressure: pressure) - (1 - burntShare) * cooling)
                (added, addedBurnt) = (added + flow, addedBurnt + flow * burntShare)
            } else {
                gain += flow * leaving
                (added, addedBurnt) = (added + flow, addedBurnt + flow * share)
            }
        }
        let intakeArea = spec.valves.intakeArea(at: at)
        if intakeArea > 0 {
            let runner = intakeRunners[index]
            let face = EngineBoundary.face(of: network.pipes[runner], at: .end, against: outside, through: .orifice(area: intakeArea), step: dt)
            faces.append((runner, .end, face))
            try take(face, inward: 1)
        }
        let exhaustArea = spec.valves.exhaustArea(at: at)
        if exhaustArea > 0 {
            let runner = exhaustRunners[index]
            let face = EngineBoundary.face(of: network.pipes[runner], at: .start, against: outside, through: .orifice(area: exhaustArea), step: dt)
            faces.append((runner, .start, face))
            try take(face, inward: -1)
            if face.mass > 0 { (cylinder.outflow, cylinder.outflowHeat) = (cylinder.outflow + dt * face.mass, cylinder.outflowHeat + dt * face.mass * temperature) }
        }
        let film = EngineCycle.filmCoefficient(
            bore: geometry.bore, pressure: pressure, temperature: temperature,
            gasSpeed: EngineCycle.exchangeGasSpeed(meanPistonSpeed: geometry.meanPistonSpeed(rpm: rpm)))
        let loss = film * geometry.wallArea(at: at) * (temperature - spec.wallTemperature)
        let work = pressure * geometry.volumeRate(at: at) * turn
        cylinder.energy += dt * (gain - loss) - work
        cylinder.heat += dt * loss
        cylinder.mass += dt * added
        cylinder.burntMass += dt * addedBurnt
        cylinder.work += work
        if at >= .pi && at < 3 * .pi { cylinder.pumping += work }
        cylinder.film += film * turn
        cylinder.filmTemperature += film * temperature * turn
        cylinders[index] = cylinder
    }

    /// One more cycle at `rpm` from where the bench settles there: what leaves the tail pipe's end and what the intake pipe's mouth
    /// takes in, kg/s, at the start of each step.
    mutating func breath(_ rpm: Double) throws -> EngineBreath {
        _ = try point(rpm)
        var breath = EngineBreath(rpm: rpm, cylinders: cylinders.count), time = 0.0
        let end = angle + 4 * .pi
        while angle < end {
            breath.times.append(time)
            // The pipes meet the room at two ends: the one a pipe starts from is the intake's mouth, the one a pipe ends in the tail.
            for link in network.links where network.volumes[link.volume].fixed {
                let (pipe, room) = (network.pipes[link.pipe], network.volumes[link.volume].outside)
                let mass = EngineBoundary.face(of: pipe, at: link.end, against: room, through: link.opening, step: 0).mass
                let volume = EngineBoundary.volumeFlow(of: pipe, at: link.end, against: room)
                if link.end == .start {
                    breath.intake.append(mass)
                    breath.intakeVolume.append(volume)
                } else {
                    breath.exhaust.append(mass)
                    breath.exhaustVolume.append(volume)
                }
            }
            time += try turn(rpm)
        }
        return breath
    }

    /// The bench at `rpm`: whole cycles until the charges settle, then the cylinders' last cycles averaged.
    mutating func point(_ rpm: Double) throws -> EnginePoint {
        let spec = run.spec
        var (cycles, previous, changes, check) = (0, [Double](), [Double](), angle + 4 * .pi)
        var unsettled = false
        while true {
            _ = try turn(rpm)
            guard angle >= check else { continue }
            cycles += 1
            check += 4 * .pi
            // A volume of gas the cylinders refill only every few cycles (a large plenum warming by what the valves push back) settles as
            // a geometric series: what is still to come is the change over 1 − the ratio of the last two changes. The first cycles jump
            // about before the series sets in, so the larger of the two changes counts.
            let trapped = cylinders.map { $0.finished?.sum.trapped ?? 0 }
            let change = zip(trapped, previous).map { abs($0 - $1) / max($1, 1e-12) }
            let remaining = zip(change, changes).map { now, before in max(now, before) / (1 - min(0.9, before > 0 ? now / before : 0.9)) }
            let settled = cycles >= 4 && trapped.allSatisfy { $0 > 0 } && remaining.count == trapped.count && remaining.allSatisfy { $0 < 0.003 }
            (previous, changes) = (trapped, change)
            if settled { break }
            if cycles >= 20 {
                unsettled = true
                break
            }
        }
        let finished = cylinders.compactMap(\.finished)
        guard !finished.isEmpty else { throw EngineError.noTemperature }
        let count = Double(finished.count)
        func mean(_ value: (EngineCycleSum) -> Double) -> Double { finished.map { value($0.sum) }.reduce(0, +) / count }
        let peak = finished.max { $0.sum.peakPressure < $1.sum.peakPressure }?.sum
        let sum = EngineCycleSum(
            work: mean(\.work), pumping: mean(\.pumping), peakPressure: peak?.peakPressure ?? 0, peakAngle: peak?.peakAngle ?? 0,
            filmIntegral: mean(\.filmIntegral), filmTemperatureIntegral: mean(\.filmTemperatureIntegral),
            pressureRise: finished.map(\.sum.pressureRise).max() ?? 0, trapped: mean(\.trapped), residual: mean(\.residual),
            exhaustTemperature: mean(\.exhaustTemperature), heatLoss: mean(\.heatLoss))
        var warnings: [String] = []
        if case let .spark(_, octane, slow) = mode {
            warnings += slow
            if octane == nil {
                warnings.append("hydrogen has no octane number to stop at: any hot spot lights it, so pre-ignition and backfire are its limits, not knock")
            }
        }
        for warning in finished.compactMap(\.burn.warning) where !warnings.contains(warning) { warnings.append(warning) }
        if unsettled { warnings.append("the pipes had not settled after 20 cycles: these numbers are of the last of them") }
        var (duration, cost) = (spec.burnDuration, 0.0)
        if case let .spark(best, _, _) = mode {
            duration = best.duration
            for cycle in finished where cycle.burn.limited { cost += try run.knockCost(cycle.charge, rpm: rpm, best: best, against: cycle.closed) / count }
        }
        return run.point(
            rpm, sum: sum, duration: duration, delay: finished.map(\.burn.delay).reduce(0, +) / count,
            knock: (finished.map(\.burn.retard).reduce(0, +) / count, finished.contains { $0.burn.limited }, cost, warnings))
    }

    /// Turns the crank one step at `rpm`, the cylinders and the pipes together, and tells the seconds the step took.
    private mutating func turn(_ rpm: Double) throws -> Double {
        let spec = run.spec, omega = rpm * .pi / 30, ending = run.closing + 4 * .pi
        let dt = min(network.maxStep(cfl: 0.8), Self.largestTurn / omega), turn = omega * dt
        var faces: [(pipe: Int, end: EngineNetwork.End, face: EnginePipeFlow.Face)] = []
        for index in cylinders.indices {
            let at = local(index, at: angle)
            if cylinders[index].open {
                try step(index, at: at, turn: turn, dt: dt, rpm: rpm, faces: &faces)
                if at + turn >= ending {
                    let cylinder = cylinders[index]
                    var charge: EngineRun.Charge = (cylinder.mass, cylinder.temperature, min(1, max(0, cylinder.burntMass / cylinder.mass)))
                    if spec.delivery == .direct {
                        let shut = EngineExchange.End(
                            mass: charge.mass, temperature: charge.temperature, pressure: cylinder.pressure, burnt: charge.residual, work: 0, pumping: 0,
                            filmIntegral: 0, filmTemperatureIntegral: 0, exhaustTemperature: charge.temperature, heatLoss: 0)
                        charge = try EngineBench.injected(shut, spec: spec, fresh: run.fresh, closing: run.closing, evaporation: run.evaporation)
                    }
                    try close(index, charge: charge, rpm: rpm)
                }
            } else if at < spec.valves.exhaustOpening && at + turn >= spec.valves.exhaustOpening {
                try open(index)
            }
        }
        network.advance(dt, given: faces)
        angle += turn
        return dt
    }
}
