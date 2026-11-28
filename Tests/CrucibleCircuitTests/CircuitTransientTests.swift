import Foundation
import Testing

@testable import CrucibleCircuit

/// Circuits through time against the formulas of their capacitors and coils.
@Suite struct CircuitTransientTests {
    /// The largest difference between a trace's line and `formula` at the trace's moments.
    private func worst(_ line: [Double]?, _ times: [Double], _ formula: (Double) -> Double) -> Double {
        guard let line, line.count == times.count else { return .infinity }
        return zip(line, times).map { abs($0 - formula($1)) }.max() ?? .infinity
    }

    @Test func aCapacitorFillsThroughAResistorByItsExponent() throws {
        // 5 V switched on to 1 kΩ and 1 µF: the capacitor's voltage is 5 (1 − e^(−t/τ)) with τ = 1 ms, and the current 5 mA e^(−t/τ).
        var circuit = Circuit()
        circuit.voltage("V", plus: "in", minus: "0", .step(5))
        circuit.resistor("R", "in", "out", ohms: 1000)
        circuit.capacitor("C", "out", "0", farads: 1e-6)
        let trace = try circuit.transient(step: 1e-5, until: 5e-3)
        #expect(trace.times.count == 501 && trace.times[0] == 0 && abs(trace.times[500] - 5e-3) < 1e-15 && abs(trace.times[1] - 1e-5) < 1e-18)
        // At a hundredth of τ a step, the line is within a twentieth of a percent of 5 V everywhere, the gate being half a percent.
        let off = worst(trace.voltages["out"], trace.times) { 5 * (1 - exp(-$0 / 1e-3)) }
        #expect(off < 0.0005 * 5, "\(off)")
        let current = worst(trace.currents["C"], trace.times) { $0 > 0 ? 0.005 * exp(-$0 / 1e-3) : 0 }
        #expect(current < 0.005 * 0.006, "\(current)")
        #expect(trace.voltages["out"]?[0] == 0 && trace.voltages["0"] == [Double](repeating: 0, count: 501) && trace.currents["R"]?[0] == 0)
        // A step ten times finer is a hundred times closer after the first step, which is the rule's mark: the error goes as the
        // step squared.
        let fine = try circuit.transient(step: 1e-6, until: 5e-3)
        let fineOff = worst(fine.voltages["out"], fine.times) { 5 * (1 - exp(-$0 / 1e-3)) }
        #expect(fineOff < off / 50 && fine.times.count == 5001, "\(fineOff) after \(off)")
    }

    @Test func aCircuitAtRestStaysAsItIs() throws {
        // The same capacitor behind a source that was always on: full from the start, and nothing moves.
        var circuit = Circuit()
        circuit.voltage("V", plus: "in", minus: "0", .constant(5))
        circuit.resistor("R", "in", "out", ohms: 1000)
        circuit.capacitor("C", "out", "0", farads: 1e-6)
        circuit.inductor("L", "out", "end", henries: 1e-3)
        circuit.resistor("R2", "end", "0", ohms: 4000)
        let trace = try circuit.transient(step: 1e-5, until: 1e-3)
        // 5 V over 1 kΩ, the coil and 4 kΩ: 1 mA, and 4 V on the capacitor.
        #expect(trace.voltages["out"]?.allSatisfy { abs($0 - 4) < 1e-9 } == true && trace.currents["L"]?.allSatisfy { abs($0 - 0.001) < 1e-12 } == true)
        #expect(trace.currents["C"]?.allSatisfy { abs($0) < 1e-12 } == true)
    }

    @Test func aCoilLetsItsCurrentRiseByItsExponent() throws {
        // 10 V switched on to 100 Ω and 10 mH: the current is 0.1 (1 − e^(−t/τ)) with τ = L/R = 0.1 ms.
        var circuit = Circuit()
        circuit.voltage("V", plus: "in", minus: "0", .step(10))
        circuit.resistor("R", "in", "a", ohms: 100)
        circuit.inductor("L", "a", "0", henries: 0.01)
        let trace = try circuit.transient(step: 1e-6, until: 5e-4)
        let off = worst(trace.currents["L"], trace.times) { 0.1 * (1 - exp(-$0 / 1e-4)) }
        #expect(off < 0.0005 * 0.1, "\(off)")
        // The coil's voltage is what the resistor leaves: 10 e^(−t/τ) after the switch.
        let volts = worst(trace.voltages["a"], trace.times) { $0 > 0 ? 10 * exp(-$0 / 1e-4) : 0 }
        #expect(volts < 0.006 * 10, "\(volts)")
    }

    @Test func aCoilAndACapacitorRingAsTheirFormulaSays() throws {
        // 1 V switched on to 10 Ω, 1 mH and 1 µF in a row. α = R/2L = 5000 1/s and ω₀ = 1/√(LC) = 31 623 rad/s: the capacitor's
        // voltage rings, 1 − e^(−αt) (cos ωt + α/ω sin ωt) with ω = √(ω₀² − α²) = 31 225 rad/s. A thousand steps to a turn.
        func row(_ ohms: Double, step: Double, until end: Double) throws -> Circuit.Trace {
            var circuit = Circuit()
            circuit.voltage("V", plus: "in", minus: "0", .step(1))
            circuit.resistor("R", "in", "a", ohms: ohms)
            circuit.inductor("L", "a", "b", henries: 1e-3)
            circuit.capacitor("C", "b", "0", farads: 1e-6)
            return try circuit.transient(step: step, until: end)
        }
        let (alpha, natural) = (5000.0, 1 / (1e-3 * 1e-6).squareRoot()), turning = (natural * natural - alpha * alpha).squareRoot()
        let ringing = try row(10, step: 2e-7, until: 2e-3)
        let off = worst(ringing.voltages["b"], ringing.times) { 1 - exp(-alpha * $0) * (cos(turning * $0) + alpha / turning * sin(turning * $0)) }
        #expect(off < 0.005 && off > 0, "\(off)")
        // It goes above its source: the first top, at t = π/ω, is 1 + e^(−απ/ω) = 1.605 V.
        #expect(abs((ringing.voltages["b"]?.max() ?? 0) - (1 + exp(-alpha * .pi / turning))) < 0.001)
        // With 200 Ω, α = 100 000 1/s is above ω₀ and nothing rings: the voltage creeps up as 1 − (s₂ e^(s₁t) − s₁ e^(s₂t)) / (s₂ − s₁)
        // with s = −α ± √(α² − ω₀²), and never passes 1 V.
        let heavy = 100_000.0, root = (heavy * heavy - natural * natural).squareRoot(), (slow, fast) = (-heavy + root, -heavy - root)
        let creeping = try row(200, step: 2e-7, until: 2e-3)
        let offHeavy = worst(creeping.voltages["b"], creeping.times) { 1 - (fast * exp(slow * $0) - slow * exp(fast * $0)) / (fast - slow) }
        #expect(offHeavy < 0.005 && (creeping.voltages["b"]?.max() ?? 2) <= 1, "\(offHeavy)")
    }

    @Test func aTankKeepsItsSwingForFiftyTurns() throws {
        // 1 mA switched into a coil of 1 mH beside a capacitor of 1 µF: the coil's current swings as 1 − cos ω₀t milliamperes, for
        // ever, there being nothing to lose energy in. After fifty turns, 10 ms, the swing is what it was: the rule loses none.
        var circuit = Circuit()
        circuit.current("I", from: "0", to: "a", .step(0.001))
        circuit.inductor("L", "a", "0", henries: 1e-3)
        circuit.capacitor("C", "a", "0", farads: 1e-6)
        let trace = try circuit.transient(step: 2e-7, until: 1e-2)
        let natural = 1 / (1e-3 * 1e-6).squareRoot()
        let current = try #require(trace.currents["L"])
        #expect((current[..<2000].max() ?? 0) > 0.001999 && abs((current[48000...].max() ?? 0) - (current[..<2000].max() ?? 1)) < 1e-8, "\(current[48000...].max() ?? 0)")
        // And the line is the formula's, to the small slip in time that a thousand steps to a turn leave after fifty turns.
        let off = worst(trace.currents["L"], trace.times) { 0.001 * (1 - cos(natural * $0)) }
        #expect(off < 0.005 * 0.002, "\(off)")
    }

    @Test func aFilterAtItsCornerPassesSeventyPercent() throws {
        // A sine of 1 V at 159.155 Hz, where 1 kΩ and 1 µF have ωRC = 1: once the start has died away, the capacitor's voltage
        // swings 1/√2 V, an eighth of a turn behind.
        let hertz = 1 / (2 * Double.pi * 1e-3)
        var circuit = Circuit()
        circuit.voltage("V", plus: "in", minus: "0", .sine(amplitude: 1, hertz: hertz))
        circuit.resistor("R", "in", "out", ohms: 1000)
        circuit.capacitor("C", "out", "0", farads: 1e-6)
        let period = 1 / hertz, trace = try circuit.transient(step: period / 2000, until: 12 * period)
        let last = try #require(trace.voltages["out"]?[22000...])
        #expect(abs((last.max() ?? 0) - 0.5.squareRoot()) < 0.0005 && abs((last.min() ?? 0) + 0.5.squareRoot()) < 0.0005, "\(last.max() ?? 0)")
        // The steady line: (sin ωt − cos ωt) / 2, the start's e^(−t/τ) / 2 gone after 10 turns of 2π τ each.
        let steady = worst(Array(last), Array(trace.times[22000...])) { (sin(2 * .pi * hertz * $0) - cos(2 * .pi * hertz * $0)) / 2 }
        #expect(steady < 0.0005, "\(steady)")
    }
}
