import Foundation

/// The open part of the cycle, from exhaust opening to intake closing: one zone of fresh charge and burnt gas whose mass changes
/// through the valves. Gas pushed back into the intake waits behind the valve and is the first drawn in again; only then does fresh
/// charge follow. Gas drawn back from the exhaust is burnt, at the temperature the cylinder had when the exhaust opened.
enum EngineExchange {
    struct End {
        var mass: Double
        var temperature: Double
        var pressure: Double
        /// The burnt share by mass: the residual for the next cycle.
        var burnt: Double
        /// J the gas gave the piston, and over the exhaust and intake strokes alone (bottom to bottom).
        var work: Double
        var pumping: Double
        /// ∫h dθ and ∫h T dθ with the valves open, as `EngineCycleResult` has them.
        var filmIntegral: Double
        var filmTemperatureIntegral: Double
        /// K: the temperature of the gas that left through the exhaust, weighed by its mass; the cylinder's at the exhaust's opening when
        /// none left.
        var exhaustTemperature: Double
        /// J the gas lost to the walls with the valves open.
        var heatLoss: Double
    }

    /// `evaporation` is the heat, J per kilogram of what comes in, that fuel arriving as a liquid takes from the charge as it evaporates.
    static func run(
        _ spec: EngineSpec, fresh: EngineMixture, mass: Double, temperature: Double, pressure: Double, burnt: Double, rpm: Double, step: Double,
        evaporation: Double
    ) throws -> End {
        let geometry = spec.geometry, valves = spec.valves, omega = rpm * .pi / 30
        let inlet = try fresh.unburnt(spec.intakeTemperature)
        let inletGamma = (inlet.heatCapacity + inlet.gasConstant) / inlet.heatCapacity
        let exhaustGas = try fresh.burnt(temperature, pressure: spec.exhaustPressure)
        let exhaustGamma = (exhaustGas.heatCapacity + exhaustGas.gasConstant) / exhaustGas.heatCapacity
        var last = (temperature, pressure)
        // Below this share of the cylinder's mass the pocket is empty: its make-up and heat are then ratios of rounding.
        let empty = 1e-9

        /// d(U, m, m_burnt, W, pocket mass, its burnt mass, its enthalpy, ∫h, ∫h T, exhaust outflow, outflow times its temperature, heat
        /// lost)/dθ
        /// over a step of `span` rad: the pocket is the gas pushed back into the intake.
        func rates(_ angle: Double, _ y: [Double], span: Double) throws -> [Double] {
            let (energy, mass, share) = (y[0], y[1], min(1, max(0, y[2] / y[1])))
            var (dPocket, dPocketBurnt, dPocketEnthalpy) = (0.0, 0.0, 0.0)
            let volume = geometry.volume(at: angle)
            last = try EngineCycle.temperatureHolding(energy, mass: mass, burnt: share, volume: volume, fluid: fresh, from: last)
            let (t, p) = last
            let unburnt = try fresh.unburnt(t), burntGas = try fresh.burnt(t, pressure: p)
            let gas = (1 - share) * unburnt.gasConstant + share * burntGas.gasConstant
            let heat = (1 - share) * unburnt.heatCapacity + share * burntGas.heatCapacity
            let gamma = (heat + gas) / heat
            let enthalpy = (1 - share) * unburnt.energy + share * burntGas.energy + gas * t
            var (dEnergy, dMass, dBurnt, leaving) = (0.0, 0.0, 0.0, 0.0)
            let intake = valves.intakeArea(at: angle), exhaust = valves.exhaustArea(at: angle)
            // Near equal pressures the orifice law is stiff: a step may pass no more than the mass that would bring the cylinder to the
            // pressure on the other side of the valve, so the flow settles instead of chattering.
            func limited(_ flow: Double, _ other: Double) -> Double { min(flow, abs(other - p) * volume / (gamma * gas * t) * omega / span) }
            if spec.intakePressure > p {
                let flow = EngineValves.massFlow(
                    area: intake, upstreamPressure: spec.intakePressure, upstreamTemperature: spec.intakeTemperature, downstreamPressure: p,
                    gasConstant: inlet.gasConstant, gamma: inletGamma).limited(by: limited, spec.intakePressure)
                if y[4] > empty * mass {
                    // What was pushed back comes in first, with its own make-up and heat.
                    let (burntShare, specific) = (min(1, max(0, y[5] / y[4])), y[6] / y[4])
                    (dEnergy, dMass, dBurnt) = (dEnergy + flow * specific, dMass + flow, dBurnt + flow * burntShare)
                    (dPocket, dPocketBurnt, dPocketEnthalpy) = (-flow, -flow * burntShare, -flow * specific)
                } else {
                    (dEnergy, dMass) = (dEnergy + flow * (inlet.energy + inlet.gasConstant * spec.intakeTemperature - evaporation), dMass + flow)
                }
            } else {
                let flow = EngineValves.massFlow(
                    area: intake, upstreamPressure: p, upstreamTemperature: t, downstreamPressure: spec.intakePressure, gasConstant: gas, gamma: gamma
                ).limited(by: limited, spec.intakePressure)
                (dEnergy, dMass, dBurnt) = (dEnergy - flow * enthalpy, dMass - flow, dBurnt - flow * share)
                (dPocket, dPocketBurnt, dPocketEnthalpy) = (flow, flow * share, flow * enthalpy)
            }
            if p > spec.exhaustPressure {
                let flow = EngineValves.massFlow(
                    area: exhaust, upstreamPressure: p, upstreamTemperature: t, downstreamPressure: spec.exhaustPressure, gasConstant: gas, gamma: gamma
                ).limited(by: limited, spec.exhaustPressure)
                (dEnergy, dMass, dBurnt, leaving) = (dEnergy - flow * enthalpy, dMass - flow, dBurnt - flow * share, flow)
            } else {
                let flow = EngineValves.massFlow(
                    area: exhaust, upstreamPressure: spec.exhaustPressure, upstreamTemperature: temperature, downstreamPressure: p,
                    gasConstant: exhaustGas.gasConstant, gamma: exhaustGamma).limited(by: limited, spec.exhaustPressure)
                (dEnergy, dMass, dBurnt) = (dEnergy + flow * (exhaustGas.energy + exhaustGas.gasConstant * temperature), dMass + flow, dBurnt + flow)
            }
            let film = EngineCycle.filmCoefficient(
                bore: geometry.bore, pressure: p, temperature: t, gasSpeed: EngineCycle.exchangeGasSpeed(meanPistonSpeed: geometry.meanPistonSpeed(rpm: rpm)))
            let loss = film * geometry.wallArea(at: angle) * (t - spec.wallTemperature)
            let work = p * geometry.volumeRate(at: angle)
            return [
                (dEnergy - loss) / omega - work, dMass / omega, dBurnt / omega, work, dPocket / omega, dPocketBurnt / omega, dPocketEnthalpy / omega, film,
                film * t, leaving / omega, leaving * t / omega, loss / omega,
            ]
        }

        let unburntStart = try fresh.unburnt(temperature), burntStart = try fresh.burnt(temperature, pressure: pressure)
        var y = [mass * ((1 - burnt) * unburntStart.energy + burnt * burntStart.energy), mass, mass * burnt, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        var pumping = 0.0
        // Split at the bottom dead centres so that the pumping work is counted over exactly the exhaust and intake strokes.
        for (from, to) in [(valves.exhaustOpening, Double.pi), (.pi, 3 * .pi), (3 * .pi, valves.intakeClosing)] where to > from {
            let before = y[3]
            var angle = from
            while angle < to - 1e-12 {
                let h = min(step, to - angle)
                let k1 = try rates(angle, y, span: h)
                let k2 = try rates(angle + h / 2, zip(y, k1).map { $0 + h / 2 * $1 }, span: h)
                let k3 = try rates(angle + h / 2, zip(y, k2).map { $0 + h / 2 * $1 }, span: h)
                let k4 = try rates(angle + h, zip(y, k3).map { $0 + h * $1 }, span: h)
                y = y.indices.map { y[$0] + h / 6 * (k1[$0] + 2 * k2[$0] + 2 * k3[$0] + k4[$0]) }
                // A pocket drawn empty within a step stays empty: the step's small overshoot is fresh charge.
                if y[4] < empty * y[1] { (y[4], y[5], y[6]) = (0, 0, 0) }
                angle += h
            }
            if from == .pi { pumping = y[3] - before }
        }
        let share = min(1, max(0, y[2] / y[1]))
        let end = try EngineCycle.temperatureHolding(
            y[0], mass: y[1], burnt: share, volume: geometry.volume(at: valves.intakeClosing), fluid: fresh, from: last)
        return End(
            mass: y[1], temperature: end.temperature, pressure: end.pressure, burnt: share, work: y[3], pumping: pumping, filmIntegral: y[7],
            filmTemperatureIntegral: y[8], exhaustTemperature: y[9] > 0 ? y[10] / y[9] : temperature, heatLoss: y[11])
    }
}

extension Double {
    /// This flow, no more than `limit` allows for the pressure `other` across the valve.
    fileprivate func limited(by limit: (Double, Double) -> Double, _ other: Double) -> Double { limit(self, other) }
}
