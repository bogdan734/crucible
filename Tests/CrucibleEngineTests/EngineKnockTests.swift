import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// Knock by Livengood and Wu over Douaud and Eyzat's delay: the hand numbers of `docs/research/2026-11-12-fuels-note.md` §2.
@Suite struct EngineKnockTests {
    @Test func douaudEyzatGivesTheNoteDelays() {
        // 40 atm and 800 K: 2.80 ms at 91, 3.24 at 95, 3.61 at 98, 5.18 at 109.
        for (octane, milliseconds) in [(91.0, 2.80), (95, 3.24), (98, 3.61), (109, 5.18)] {
            let delay = EngineKnock.delay(octane: octane, pressure: 40 * 101_325, temperature: 800) * 1000
            #expect(abs(delay / milliseconds - 1) < 0.005, "\(octane): \(delay) ms")
        }
    }

    @Test func theOctaneIndexFollowsKalghatgi() {
        // RON − K (RON − MON): the pump average K = 0.5 takes 95 / 85 to 90; a modern boosted engine at K = −0.5 sees 100.
        #expect(EngineKnock.octane(ron: 95, mon: 85, k: 0.5) == 90 && EngineKnock.octane(ron: 95, mon: 85, k: 0) == 95)
        #expect(EngineKnock.octane(ron: 95, mon: 85, k: -0.5) == 100)
    }

    /// A trace of `count` steps of one degree from the angle 0, at `pressure` Pa all along, the charge at `temperature` K at its start.
    private func trace(pressure: (Double) -> Double, temperature: Double, count: Int = 180) -> EngineCycleResult {
        let angles = (0...count).map { Double($0) * .pi / 180 }
        return EngineCycleResult(
            angles: angles, pressures: angles.map(pressure), temperatures: [temperature] + Array(repeating: 0, count: count), work: 0, heatLoss: 0,
            filmIntegral: 0, filmTemperatureIntegral: 0, peakPressure: 0, peakAngle: 0, peakTemperature: 0)
    }

    @Test func aSteadyStateSpendsItsDelayInItsOwnTime() throws {
        // 40 atm and 800 K held for 90° at 1000 rpm, 15 ms: 15 / 3.244 of its delay at 95.
        let gas = EngineIdealGas(heatCapacity: 718, gasConstant: 287, heatRelease: 0)
        let steady = trace(pressure: { _ in 40 * 101_325 }, temperature: 800)
        let spent = try EngineKnock.integral(steady, unburnt: gas, octane: 95, rpm: 1000, end: .pi / 2)
        #expect(abs(spent - 0.015 / EngineKnock.delay(octane: 95, pressure: 40 * 101_325, temperature: 800)) < 1e-9, "\(spent)")
        // Pressed from 20 to 40 atm over the 90°, the unburnt gas warms along its isentrope, T (p/p₀)^(R/c_p), and spends its delay sooner.
        let pressed = trace(pressure: { angle in 20 * 101_325 * (1 + min(angle, .pi / 2) / (.pi / 2)) }, temperature: 650)
        let warmer = try EngineKnock.integral(pressed, unburnt: gas, octane: 95, rpm: 1000, end: .pi / 2)
        let colder = try EngineKnock.integral(trace(pressure: { _ in 20 * 101_325 }, temperature: 650), unburnt: gas, octane: 95, rpm: 1000, end: .pi / 2)
        #expect(warmer > 2 * colder, "\(warmer) against \(colder)")
        // Against the same integral taken a hundred times finer, the gas at T₀ (p/p₀)^(R/c_p) exactly.
        var fine = 0.0
        for index in 0..<9000 {
            let angle = (Double(index) + 0.5) * .pi / 18000
            let pressure = 20 * 101_325 * (1 + angle / (.pi / 2))
            let temperature = 650 * pow(pressure / (20 * 101_325), 287.0 / 1005)
            fine += .pi / 18000 / (1000 * .pi / 30) / EngineKnock.delay(octane: 95, pressure: pressure, temperature: temperature)
        }
        #expect(abs(warmer / fine - 1) < 1e-3, "\(warmer) against \(fine)")
    }
}
