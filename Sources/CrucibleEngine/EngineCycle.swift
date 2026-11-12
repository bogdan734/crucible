import Foundation

/// What is in the cylinder when it closes: kg, K, and the crank angle, rad from the firing top dead centre.
public struct EngineCharge: Equatable, Sendable {
    public var mass: Double
    public var temperature: Double
    public var angle: Double

    public init(mass: Double, temperature: Double, angle: Double) {
        self.mass = mass
        self.temperature = temperature
        self.angle = angle
    }
}

/// How the charge burns: from `start` over `duration` (rad) along Wiebe's curve (a = 5, m = 2, Heywood §9.2), to a share `efficiency`.
public struct EngineCombustion: Equatable, Sendable {
    public var start: Double
    public var duration: Double
    public var efficiency: Double
    /// The share of the charge that burns at once, over `premixedDuration`, as the fuel a diesel has mixed in its delay does; 0 for a
    /// spark flame.
    public var premixedShare: Double
    public var premixedDuration: Double

    public init(start: Double, duration: Double, efficiency: Double, premixedShare: Double = 0, premixedDuration: Double = 0) {
        self.start = start
        self.duration = duration
        self.efficiency = efficiency
        self.premixedShare = premixedShare
        self.premixedDuration = premixedDuration
    }

    /// The share of the charge burnt at `angle`, reaching `efficiency` at the end of the burn: Wiebe's law, or two of them started
    /// together, the premixed part and the rest.
    func burnt(at angle: Double) -> Double {
        func wiebe(_ duration: Double) -> Double {
            let progress = (angle - start) / duration
            guard progress > 0 else { return 0 }
            guard progress < 1 else { return 1 }
            return (1 - exp(-5 * pow(progress, 3))) / (1 - exp(-5))
        }
        let premixed = premixedShare > 0 ? premixedShare * wiebe(premixedDuration) : 0
        return efficiency * ((1 - premixedShare) * wiebe(duration) + premixed)
    }
}

public struct EngineCycleResult: Equatable, Sendable {
    /// rad, Pa and K at each step.
    public var angles: [Double]
    public var pressures: [Double]
    public var temperatures: [Double]
    /// J the gas gave the piston from closing to opening, and the heat it lost to the walls.
    public var work: Double
    public var heatLoss: Double
    /// ∫h dθ and ∫h T dθ over the span, Woschni's coefficient h in W/(m²·K): what the walls see of the gas, for its means over a cycle.
    public var filmIntegral: Double
    public var filmTemperatureIntegral: Double
    public var peakPressure: Double
    public var peakAngle: Double
    public var peakTemperature: Double
}

/// The closed part of the cycle, one zone of one temperature: dU = −p dV − δQ, integrated over the crank angle by Runge and Kutta's
/// fourth order. The temperature is the one at which the charge, burnt as far as Wiebe says, holds that energy; heat leaves by
/// Woschni's correlation (Heywood eq. 12.19) to walls of one temperature, or not at all.
public enum EngineCycle {
    /// Woschni's coefficient of heat transfer, W/(m²·K): bore in m, pressure in Pa, temperature in K, gas speed in m/s.
    static func filmCoefficient(bore: Double, pressure: Double, temperature: Double, gasSpeed: Double) -> Double {
        3.26 * pow(bore, -0.2) * pow(pressure / 1000, 0.8) * pow(temperature, -0.55) * pow(gasSpeed, 0.8)
    }

    /// Woschni's gas speed, m/s, while the valves are shut: 2.28 times the mean piston speed, and 3.24e-3 m/(s·K) of the rise of
    /// pressure over the motored one, V_d T_r (p − p_m) / (p_r V_r), in kelvin, once burning has started.
    static func gasSpeed(meanPistonSpeed: Double, combustionRise: Double) -> Double { 2.28 * meanPistonSpeed + 3.24e-3 * combustionRise }

    /// Woschni's gas speed while a valve is open, m/s: 6.18 times the mean piston speed.
    static func exchangeGasSpeed(meanPistonSpeed: Double) -> Double { 6.18 * meanPistonSpeed }

    /// The temperature and pressure at which `mass` kg in `volume` m³, a share `burnt` of it burnt, holds `energy` J: Newton's
    /// method from `start`.
    static func temperatureHolding(
        _ energy: Double, mass: Double, burnt share: Double, volume: Double, fluid: some EngineFluid, from start: (Double, Double)
    ) throws -> (temperature: Double, pressure: Double) {
        var (t, p) = start
        for _ in 0..<60 {
            let fresh = try fluid.unburnt(t)
            let burnt = share > 0 ? try fluid.burnt(t, pressure: p) : fresh
            let held = mass * ((1 - share) * fresh.energy + share * burnt.energy)
            let change = (energy - held) / (mass * ((1 - share) * fresh.heatCapacity + share * burnt.heatCapacity))
            t += change
            p = mass * ((1 - share) * fresh.gasConstant + share * burnt.gasConstant) * t / volume
            if abs(change) < 1e-10 * t { return (t, p) }
        }
        throw EngineError.noTemperature
    }

    public static func closed(
        geometry: EngineGeometry, fluid: some EngineFluid, charge: EngineCharge, opening: Double, combustion: EngineCombustion?,
        wallTemperature: Double?, rpm: Double, step: Double = .pi / 720
    ) throws -> EngineCycleResult {
        let mass = charge.mass, omega = rpm * .pi / 30
        let start = try fluid.unburnt(charge.temperature)
        let reference = (pressure: mass * start.gasConstant * charge.temperature / geometry.volume(at: charge.angle), volume: geometry.volume(at: charge.angle))
        let gamma = (start.heatCapacity + start.gasConstant) / start.heatCapacity
        var temperature = charge.temperature, pressure = reference.pressure

        func state(_ angle: Double, _ energy: Double) throws -> (temperature: Double, pressure: Double) {
            try temperatureHolding(
                energy, mass: mass, burnt: combustion?.burnt(at: angle) ?? 0, volume: geometry.volume(at: angle), fluid: fluid,
                from: (temperature, pressure))
        }

        /// d(U, W, Q)/dθ at `angle`.
        func rates(_ angle: Double, _ energy: Double) throws -> (energy: Double, work: Double, heat: Double, film: Double, filmTemperature: Double) {
            (temperature, pressure) = try state(angle, energy)
            let work = pressure * geometry.volumeRate(at: angle)
            var heat = 0.0, coefficient = 0.0
            if let walls = wallTemperature {
                let burning = combustion.map { angle >= $0.start } ?? false
                let motored = reference.pressure * pow(reference.volume / geometry.volume(at: angle), gamma)
                let rise = burning ? geometry.displacement * charge.temperature / (reference.pressure * reference.volume) * max(0, pressure - motored) : 0
                let speed = gasSpeed(meanPistonSpeed: geometry.meanPistonSpeed(rpm: rpm), combustionRise: rise)
                let film = filmCoefficient(bore: geometry.bore, pressure: pressure, temperature: temperature, gasSpeed: speed)
                heat = film * geometry.wallArea(at: angle) * (temperature - walls) / omega
                coefficient = film
            }
            return (-work - heat, work, heat, coefficient, coefficient * temperature)
        }

        var energy = mass * start.energy, work = 0.0, heatLoss = 0.0, angle = charge.angle, films = 0.0, filmTemperatures = 0.0
        var angles = [angle], pressures = [pressure], temperatures = [temperature]
        while angle < opening - 1e-12 {
            let h = min(step, opening - angle)
            let k1 = try rates(angle, energy)
            let k2 = try rates(angle + h / 2, energy + h / 2 * k1.energy)
            let k3 = try rates(angle + h / 2, energy + h / 2 * k2.energy)
            let k4 = try rates(angle + h, energy + h * k3.energy)
            energy += h / 6 * (k1.energy + 2 * k2.energy + 2 * k3.energy + k4.energy)
            work += h / 6 * (k1.work + 2 * k2.work + 2 * k3.work + k4.work)
            heatLoss += h / 6 * (k1.heat + 2 * k2.heat + 2 * k3.heat + k4.heat)
            films += h / 6 * (k1.film + 2 * k2.film + 2 * k3.film + k4.film)
            filmTemperatures += h / 6 * (k1.filmTemperature + 2 * k2.filmTemperature + 2 * k3.filmTemperature + k4.filmTemperature)
            angle += h
            (temperature, pressure) = try state(angle, energy)
            angles.append(angle)
            pressures.append(pressure)
            temperatures.append(temperature)
        }
        let peak = pressures.indices.max { pressures[$0] < pressures[$1] } ?? 0
        return EngineCycleResult(
            angles: angles, pressures: pressures, temperatures: temperatures, work: work, heatLoss: heatLoss, filmIntegral: films,
            filmTemperatureIntegral: filmTemperatures, peakPressure: pressures[peak],
            peakAngle: angles[peak], peakTemperature: temperatures.max() ?? temperature)
    }
}
