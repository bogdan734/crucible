import CrucibleChem
import Foundation

/// A rocket's nozzle: the chamber's gas expanded from rest at constant entropy, one-dimensionally and without friction or heat loss, its
/// composition re-equilibrated at every pressure (shifting), held at the chamber's (frozen), or re-equilibrated to the throat and held
/// after it; the throat is where the mass flow through an area peaks (Gordon and McBride, NASA RP-1311). A built nozzle lies between frozen
/// and shifting, less its losses.
public enum RocketNozzle {
    public enum Flow: String, CaseIterable, Sendable {
        case shifting, frozen, frozenAfterThroat
    }

    /// What a nozzle of an area ratio gives: the gas at its throat and at its exit, m/s the gas leaves at, c* (m/s), the thrust
    /// coefficient into air of the ambient pressure, and the specific impulse in vacuum and in that air, m/s.
    public struct Performance: Equatable, Sendable {
        public var throat: RocketGas
        public var exit: RocketGas
        public var exitVelocity: Double
        public var characteristicVelocity: Double
        public var areaRatio: Double
        public var thrustCoefficient: Double
        public var vacuumImpulse: Double
        public var impulse: Double
    }

    /// The nozzle frozen and shifting, and the impulse into the ambient air a built engine delivers, m/s: from the frozen one less the
    /// most of the usual losses to the shifting one less the least of them.
    public struct Band: Equatable, Sendable {
        public var frozen: Performance
        public var shifting: Performance
        public var delivered: ClosedRange<Double>
    }

    /// The share of c* and of the thrust coefficient a built engine loses, least and most (Sutton and Biblarz, Rocket Propulsion
    /// Elements, as the fuels note §3 quotes them).
    static let characteristicLoss = (least: 0.01, most: 0.06)
    static let thrustLoss = (least: 0.01, most: 0.08)

    public static func band(_ chamber: RocketGas, areaRatio: Double, ambient: Double) throws -> Band {
        let frozen = try expand(chamber, areaRatio: areaRatio, ambient: ambient, flow: .frozen)
        let shifting = try expand(chamber, areaRatio: areaRatio, ambient: ambient, flow: .shifting)
        let low = frozen.impulse * (1 - characteristicLoss.most) * (1 - thrustLoss.most)
        let high = shifting.impulse * (1 - characteristicLoss.least) * (1 - thrustLoss.least)
        return Band(frozen: frozen, shifting: shifting, delivered: min(low, high)...max(low, high))
    }

    /// `chamber` expanded through a nozzle of `areaRatio`, the exit's area over the throat's, into air at `ambient` Pa.
    public static func expand(_ chamber: RocketGas, areaRatio: Double, ambient: Double, flow: Flow) throws -> Performance {
        guard areaRatio >= 1 else { throw RocketError.areaRatio(areaRatio) }
        var guess: ChemEquilibrium.Guess?
        let atoms = chamber.atoms
        let lowest = chamber.species.compactMap { $0.gas?.ranges.first }.max() ?? 200

        /// The gas at `pressure` with the chamber's entropy, of `frozen`'s composition when given, else at equilibrium: Newton on the
        /// temperature with the secant of the last two tries for the slope, kept inside the bracket the tries have closed.
        func isentrope(_ pressure: Double, frozen: RocketGas?) throws -> RocketGas {
            func state(_ temperature: Double) throws -> RocketGas {
                if let frozen { return try frozen.frozen(at: temperature, pressure: pressure) }
                return try RocketGas.equilibrium(atoms: atoms, species: chamber.species, temperature: temperature, pressure: pressure, guess: &guess)
            }
            var (low, high) = (lowest, chamber.temperature)
            let estimate = chamber.temperature * pow(pressure / chamber.pressure, (chamber.gamma - 1) / chamber.gamma)
            var temperature = min(max(estimate, low + 1e-6), high)
            var last: (temperature: Double, excess: Double)?
            for _ in 0..<100 {
                let gas = try state(temperature), excess = gas.entropy - chamber.entropy
                if abs(excess) < 1e-10 * chamber.entropy { return gas }
                if excess > 0 { high = temperature } else { low = temperature }
                var slope = gas.heatCapacity / temperature
                if let last, last.temperature != temperature { slope = max(slope, (excess - last.excess) / (temperature - last.temperature)) }
                last = (temperature, excess)
                var next = temperature - excess / slope
                if !(next > low && next < high) { next = (low + high) / 2 }
                temperature = next
            }
            throw ChemError.noEquilibrium
        }
        func speed(_ gas: RocketGas) -> Double { (2 * max(0, chamber.enthalpy - gas.enthalpy)).squareRoot() }
        func flux(_ gas: RocketGas) -> Double { gas.density * speed(gas) }

        // The throat: the peak of the flux, by golden section between 30 % and 95 % of the chamber's pressure.
        let upstream = flow == .frozen ? chamber : nil
        let ratio = (5.0.squareRoot() - 1) / 2
        var (low, high) = (0.3 * chamber.pressure, 0.95 * chamber.pressure)
        var (left, right) = (high - ratio * (high - low), low + ratio * (high - low))
        var (atLeft, atRight) = (try isentrope(left, frozen: upstream), try isentrope(right, frozen: upstream))
        while high - low > 1e-9 * chamber.pressure {
            if flux(atLeft) < flux(atRight) {
                (low, left, atLeft) = (left, right, atRight)
                right = low + ratio * (high - low)
                atRight = try isentrope(right, frozen: upstream)
            } else {
                (high, right, atRight) = (right, left, atLeft)
                left = high - ratio * (high - low)
                atLeft = try isentrope(left, frozen: upstream)
            }
        }
        let throat = flux(atLeft) > flux(atRight) ? atLeft : atRight
        let throatFlux = flux(throat)

        // The exit: the pressure past the throat where the throat's flux spread over the area ratio is the flux, by false position on
        // the logs, the low end halved until it is past it.
        let downstream: RocketGas? = flow == .shifting ? nil : (flow == .frozen ? chamber : throat)
        func excess(_ gas: RocketGas) -> Double { log(throatFlux / flux(gas)) - log(areaRatio) }
        var (wide, narrow) = (try isentrope(throat.pressure / 2, frozen: downstream), throat)
        while excess(wide) < 0 {
            narrow = wide
            wide = try isentrope(wide.pressure / 2, frozen: downstream)
        }
        var exit = areaRatio == 1 ? throat : wide
        var (wideExcess, narrowExcess, side) = (excess(wide), excess(narrow), 0)
        for _ in 0..<200 where areaRatio > 1 {
            let (a, b) = (log(wide.pressure), log(narrow.pressure))
            exit = try isentrope(exp((a * narrowExcess - b * wideExcess) / (narrowExcess - wideExcess)), frozen: downstream)
            let found = excess(exit)
            if abs(found) < 1e-10 { break }
            if found > 0 {
                (wide, wideExcess) = (exit, found)
                if side == 1 { narrowExcess /= 2 }
                side = 1
            } else {
                (narrow, narrowExcess) = (exit, found)
                if side == -1 { wideExcess /= 2 }
                side = -1
            }
        }
        let exitSpeed = speed(exit), characteristic = chamber.pressure / throatFlux
        let vacuum = exitSpeed + exit.pressure * areaRatio / throatFlux
        let impulse = exitSpeed + (exit.pressure - ambient) * areaRatio / throatFlux
        return Performance(
            throat: throat, exit: exit, exitVelocity: exitSpeed, characteristicVelocity: characteristic, areaRatio: areaRatio,
            thrustCoefficient: impulse / characteristic, vacuumImpulse: vacuum, impulse: impulse)
    }
}
