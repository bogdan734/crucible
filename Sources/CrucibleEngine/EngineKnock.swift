import Foundation

/// Knock of a spark engine (`docs/research/2026-11-12-fuels-note.md` §2): the end gas ahead of the flame ignites by itself once it has
/// spent its delay, ∫ dt/τ = 1 (Livengood and Wu, 1955), the delay by Douaud and Eyzat (SAE 780080; Heywood eq. 9.42) from the octane
/// number the engine sees, Kalghatgi's index (2001). The constants as remembered, не проверено; the correlation was fitted to one family of
/// engines, so for any other the limit it gives is an estimate.
public enum EngineKnock {
    /// s the end gas waits at `pressure` Pa and `temperature` K before it ignites by itself: 17.68 (ON/100)^3.402 p^−1.7 exp(3800/T) ms,
    /// p in atm.
    public static func delay(octane: Double, pressure: Double, temperature: Double) -> Double {
        17.68e-3 * pow(octane / 100, 3.402) * pow(pressure / 101_325, -1.7) * exp(3800 / temperature)
    }

    /// The octane number an engine sees: RON − K (RON − MON), K its own (0.5 the pump average, near 1 for old hot engines, 0 and below
    /// for modern boosted ones).
    public static func octane(ron: Double, mon: Double, k: Double) -> Double { ron - k * (ron - mon) }

    /// ∫ dt/τ of the unburnt gas over `cycle` from its start, the intake's closing, to `end` (rad): its temperature starts at the
    /// charge's and rises along the isentrope of `unburnt` with the cylinder pressure, dT/T = R/c_p dp/p.
    public static func integral(_ cycle: EngineCycleResult, unburnt: some EngineFluid, octane: Double, rpm: Double, end: Double) throws -> Double {
        let omega = rpm * .pi / 30
        var temperature = cycle.temperatures[0], spent = 0.0
        for index in 0..<(cycle.angles.count - 1) where cycle.angles[index] < end {
            let next = min(cycle.angles[index + 1], end)
            let state = try unburnt.unburnt(temperature)
            let share = (next - cycle.angles[index]) / (cycle.angles[index + 1] - cycle.angles[index])
            let pressure = cycle.pressures[index] + share * (cycle.pressures[index + 1] - cycle.pressures[index])
            let warmed = temperature * pow(pressure / cycle.pressures[index], state.gasConstant / (state.heatCapacity + state.gasConstant))
            let middle = (pressure: (cycle.pressures[index] + pressure) / 2, temperature: (temperature + warmed) / 2)
            spent += (next - cycle.angles[index]) / omega / delay(octane: octane, pressure: middle.pressure, temperature: middle.temperature)
            temperature = warmed
        }
        return spent
    }
}
