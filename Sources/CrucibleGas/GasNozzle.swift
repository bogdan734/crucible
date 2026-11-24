import Foundation

/// What flows in a converging-diverging nozzle fed from a tank, by the pressure behind it: the quasi-one-dimensional flow of a
/// perfect gas, without loss but for a normal shock. From the tank's pressure down: a venturi, subsonic throughout; a choked throat
/// with a shock standing in the widening part; the flow the nozzle was drawn for with the jet squeezed by shocks outside
/// (overexpanded), just as drawn, or spreading outside (underexpanded).
public struct GasNozzle: Equatable, Sendable {
    public enum Regime: String, Sendable {
        case subsonic, shockInside, overexpanded, design, underexpanded
    }

    public struct Shock: Equatable, Sendable {
        /// The Mach number ahead of the shock and the nozzle's area there over the throat's.
        public let mach: Double
        public let areaRatio: Double
    }

    /// The pressures behind, over the tank's, that part the flows: the highest that chokes the throat, the one that stands a normal
    /// shock in the exit, and the one the nozzle was drawn for.
    public struct Criticals: Equatable, Sendable {
        public let choked: Double
        public let shockAtExit: Double
        public let design: Double
    }

    public let regime: Regime
    public let exitMach: Double
    /// The pressure in the exit over the tank's.
    public let exitPressure: Double
    public let shock: Shock?
    /// ṁ √(R T0) / (p0 A) on the throat's area: √γ (2 / (γ + 1))^((γ + 1) / (2 (γ − 1))) when the throat is choked.
    public let flowFunction: Double
    public let criticals: Criticals

    /// The flow in a nozzle whose exit is `areaRatio` throats, with `backPressure` of the tank's pressure behind it.
    public static func flow(areaRatio: Double, backPressure: Double, gamma: Double) throws(GasDynamics.Problem) -> GasNozzle {
        guard areaRatio >= 1 else { throw GasDynamics.Problem("a nozzle's exit is no narrower than its throat: the area ratio \(GasDynamics.text(areaRatio)) is under 1") }
        guard backPressure > 0, backPressure <= 1 else {
            throw GasDynamics.Problem("the pressure behind the nozzle is between nought and the tank's: \(GasDynamics.text(backPressure)) of it")
        }
        func pressure(at mach: Double) -> Double { 1 / GasDynamics.stagnation(mach: mach, gamma: gamma).pressure }
        // The flow function of a stream at `mach` through an area: √γ M (1 + (γ − 1)/2 M²)^(−(γ + 1) / (2 (γ − 1))).
        func flux(at mach: Double) -> Double {
            gamma.squareRoot() * mach * pow(GasDynamics.stagnation(mach: mach, gamma: gamma).temperature, -(gamma + 1) / (2 * (gamma - 1)))
        }
        let slow = try GasDynamics.mach(areaRatio: areaRatio, gamma: gamma, supersonic: false)
        let fast = try GasDynamics.mach(areaRatio: areaRatio, gamma: gamma, supersonic: true)
        let criticals = Criticals(
            choked: pressure(at: slow), shockAtExit: pressure(at: fast) * (try GasDynamics.normalShock(mach: fast, gamma: gamma)).pressure, design: pressure(at: fast))
        if backPressure > criticals.choked {
            // The exit's Mach number is the pressure's; the same mass passes the throat.
            let exit = ((pow(backPressure, -(gamma - 1) / gamma) - 1) * 2 / (gamma - 1)).squareRoot()
            return GasNozzle(regime: .subsonic, exitMach: exit, exitPressure: backPressure, shock: nil, flowFunction: flux(at: exit) * areaRatio, criticals: criticals)
        }
        let choked = flux(at: 1)
        if backPressure >= criticals.shockAtExit {
            // Behind a shock at Mach m the total pressure is s of the tank's and the throat the gas would need 1/s as wide: the exit
            // is then subsonic at areaRatio · s such throats, at s · p/p0 of the tank's pressure, which falls as the shock moves out.
            func leaving(_ mach: Double) throws(GasDynamics.Problem) -> (mach: Double, pressure: Double) {
                let loss = try GasDynamics.normalShock(mach: mach, gamma: gamma).totalPressure
                let exit = try GasDynamics.mach(areaRatio: areaRatio * loss, gamma: gamma, supersonic: false)
                return (exit, loss * pressure(at: exit))
            }
            var (low, high) = (1.0, fast)
            for _ in 0..<200 {
                let middle = (low + high) / 2
                if try leaving(middle).pressure > backPressure { low = middle } else { high = middle }
            }
            let ahead = (low + high) / 2
            return GasNozzle(
                regime: .shockInside, exitMach: try leaving(ahead).mach, exitPressure: backPressure,
                shock: Shock(mach: ahead, areaRatio: GasDynamics.areaRatio(mach: ahead, gamma: gamma)), flowFunction: choked, criticals: criticals)
        }
        let regime: Regime = abs(backPressure / criticals.design - 1) < 1e-6 ? .design : backPressure > criticals.design ? .overexpanded : .underexpanded
        return GasNozzle(regime: regime, exitMach: fast, exitPressure: criticals.design, shock: nil, flowFunction: choked, criticals: criticals)
    }
}
