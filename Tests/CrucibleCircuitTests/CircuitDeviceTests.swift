import Foundation
import Testing

@testable import CrucibleCircuit

/// Circuits with parts that bend: the diode, the transistor, a rectifier and an inverter.
@Suite struct CircuitDeviceTests {
    private let thermal = 0.025852

    /// 5 V, or what is given, behind 1 kΩ into a diode to the ground, its anode at "a".
    private func lit(_ volts: Double = 5, _ model: Circuit.Diode = .init()) -> Circuit {
        var circuit = Circuit()
        circuit.voltage("V", plus: "in", minus: "0", .constant(volts))
        circuit.resistor("R", "in", "a", ohms: 1000)
        circuit.diode("D", anode: "a", cathode: "0", model)
        return circuit
    }

    /// A transistor with its gate and its drain held by sources, its source at the ground: amperes from drain to source.
    private func channel(_ model: Circuit.Mosfet, gate: Double, drain: Double) throws -> Double {
        var circuit = Circuit()
        circuit.voltage("VG", plus: "g", minus: "0", .constant(gate))
        circuit.voltage("VD", plus: "d", minus: "0", .constant(drain))
        circuit.mosfet("M", drain: "d", gate: "g", source: "0", model)
        let state = try circuit.operatingPoint()
        // What goes down the channel comes out of the drain's source, and nothing goes into the gate.
        #expect(abs((state.currents["M"] ?? 0) + (state.currents["VD"] ?? 1)) < 1e-15 && state.currents["VG"] == 0)
        return state.currents["M"] ?? .nan
    }

    /// An inverter of 5 V: a p-channel transistor from the supply to the output and an n-channel one from the output to the ground.
    private func inverter(input: Double, modulation: Double = 0.02) throws -> Circuit.State {
        var circuit = Circuit()
        circuit.voltage("VDD", plus: "supply", minus: "0", .constant(5))
        circuit.voltage("VIN", plus: "in", minus: "0", .constant(input))
        circuit.mosfet("MP", drain: "out", gate: "in", source: "supply", .init(.p, threshold: -1, gain: 2e-4, modulation: modulation))
        circuit.mosfet("MN", drain: "out", gate: "in", source: "0", .init(.n, threshold: 1, gain: 2e-4, modulation: modulation))
        return try circuit.operatingPoint()
    }

    @Test func aDiodeFollowsItsExponent() {
        // 1e-14 A of saturation and 25.852 mV of thermal voltage: at 0.6 V, 1e-14 (e^(0.6/0.025852) − 1) = 0.12 mA, and the slope is
        // the current and the saturation current over the thermal voltage. Backwards, −1e-14 A.
        let diode = Circuit.Diode()
        let at = diode.current(at: 0.6), grown = 1e-14 * exp(0.6 / thermal)
        #expect(abs(at.amperes / (grown - 1e-14) - 1) < 1e-12 && abs(at.slope / (grown / thermal) - 1) < 1e-12 && abs(at.amperes - 1.2e-4) < 1e-5)
        #expect(diode.current(at: 0) == (0, 1e-14 / thermal) && abs(diode.current(at: -5).amperes + 1e-14) < 1e-20)
        #expect(diode.saturation == 1e-14 && diode.emission == 1 && diode.thermal == thermal)
        // An emission factor of two halves the voltage that counts.
        var soft = Circuit.Diode()
        soft.emission = 2
        #expect(abs(soft.current(at: 1.2).amperes / at.amperes - 1) < 1e-12 && abs(soft.current(at: 1.2).slope / (at.slope / 2) - 1) < 1e-12)
        #expect(diode.unit == thermal && soft.unit == 2 * thermal)
    }

    @Test func aDiodeBehindAResistorSettlesWhereBothAgree() throws {
        // 5 V behind 1 kΩ: the diode's voltage is where its exponent, and its leak, pass what the resistor lets through. Halving
        // an interval on that equation 200 times gives 0.692 543 633 V and 4.307 456 mA.
        let state = try lit().operatingPoint()
        #expect(abs((state.voltages["a"] ?? 0) - 0.692543633176399) < 1e-9, "\(state.voltages)")
        #expect(abs((state.currents["D"] ?? 0) - 0.004307456366823601) < 1e-11 && abs((state.currents["D"] ?? 0) - (state.currents["R"] ?? 1)) < 1e-11)
        // Backwards, the diode passes its saturation current and its leak of 1e-12 S: 5.01 pA, and all 5 V stand across it.
        let shut = try lit(-5).operatingPoint()
        #expect(abs((shut.currents["D"] ?? 0) + 1e-14 + 5e-12) < 1e-15 && abs((shut.voltages["a"] ?? 0) + 5) < 1e-8, "\(shut.currents)")
        #expect(abs((shut.currents["R"] ?? 0) - (shut.currents["D"] ?? 1)) < 1e-18, "\(shut.currents)")
        // A junction shuts as far as it must at once: under 300 V backwards, 300 pA of leak.
        #expect(abs((try lit(-300).operatingPoint().currents["D"] ?? 0) + 1e-14 + 3e-10) < 1e-15)
        // From 300 V the search still gets there, and the diode's voltage is up by Vt ln of the currents' ratio.
        let high = try lit(300).operatingPoint()
        let ratio = (high.currents["D"] ?? 0) / (state.currents["D"] ?? 1)
        #expect(abs((high.voltages["a"] ?? 0) - (state.voltages["a"] ?? 0) - thermal * log(ratio)) < 1e-9 && ratio > 69 && ratio < 70, "\(high.voltages)")
        // Two diodes in a row share the voltage: each has what one alone has at that current.
        var pair = Circuit()
        pair.voltage("V", plus: "in", minus: "0", .constant(5))
        pair.resistor("R", "in", "a", ohms: 1000)
        pair.diode("D1", anode: "a", cathode: "b")
        pair.diode("D2", anode: "b", cathode: "0")
        let two = try pair.operatingPoint()
        #expect(abs((two.voltages["a"] ?? 0) - 2 * (two.voltages["b"] ?? 1)) < 1e-9 && (two.voltages["b"] ?? 0) > 0.68 && (two.voltages["b"] ?? 1) < 0.70)
    }

    @Test func aDiodeThatIsNoneIsRefused() {
        for change in [{ (d: inout Circuit.Diode) in d.saturation = 0 }, { $0.emission = 0 }, { $0.thermal = -1 }] as [(inout Circuit.Diode) -> Void] {
            var model = Circuit.Diode()
            change(&model)
            #expect(throws: Circuit.Problem("D is no diode: its saturation current, its emission factor and its thermal voltage are all above nought")) {
                try lit(5, model).operatingPoint()
            }
        }
    }

    @Test func aRectifierFillsItsCapacitorOnTheWayUpAndLetsItDrainBetween() throws {
        // A sine of 10 V and 50 Hz through a diode into 100 µF beside 1 kΩ, a thousand steps to a turn, ten turns.
        var circuit = Circuit()
        circuit.voltage("V", plus: "in", minus: "0", .sine(amplitude: 10, hertz: 50))
        circuit.diode("D", anode: "in", cathode: "out")
        circuit.capacitor("C", "out", "0", farads: 1e-4)
        circuit.resistor("R", "out", "0", ohms: 1000)
        let trace = try circuit.transient(step: 2e-5, until: 0.2)
        let out = try #require(trace.voltages["out"]), through = try #require(trace.currents["D"]), load = try #require(trace.currents["R"])
        #expect(out.count == 10001 && out.allSatisfy { $0 > -1e-9 })
        // The diode never passes more backwards than its saturation current and its leak under 20 V.
        #expect(through.allSatisfy { $0 > -1e-14 - 21e-12 })
        // In the last turn the output tops out a diode's drop under the source's 10 V, and sags to the next top by what
        // 1 kΩ drains from 100 µF: with the diode shut, the output falls as e^(−t/RC), RC being 0.1 s.
        let last = 9000...10000
        let top = out[last].max() ?? 0, bottom = out[last].min() ?? 0
        #expect(top > 9.1 && top < 9.4 && bottom > 0.82 * top && bottom < 0.86 * top, "\(top) \(bottom)")
        let shut = (9000..<9990).filter { index in (0...10).allSatisfy { through[index + $0] < 1e-9 } }
        let falls = shut.map { out[$0 + 10] / out[$0] }
        #expect(falls.count > 500 && falls.allSatisfy { abs($0 / exp(-10 * 2e-5 / 0.1) - 1) < 1e-5 }, "\(falls.count)")
        // Over the last turn the diode has put in what the load has taken out, the output being where it was a turn ago.
        let (put, taken) = (through[last].dropLast().reduce(0, +) * 2e-5, load[last].dropLast().reduce(0, +) * 2e-5)
        #expect(abs(out[10000] - out[9000]) < 1e-4 && abs(put / taken - 1) < 0.005, "\(put) \(taken)")
    }

    @Test func aTransistorFollowsTheSquareLaw() throws {
        // A gain of 0.2 mA/V² and a threshold of 1 V. Gate at 3 V, 2 V over: with the drain at 5 V, above that, (0.2/2) 2² = 0.4 mA;
        // with it at 1 V, below, 0.2 (2 · 1 − 1/2) = 0.3 mA; at 2 V, where the two meet, 0.4 mA by either.
        let model = Circuit.Mosfet(.n, threshold: 1, gain: 2e-4)
        #expect(abs(try channel(model, gate: 3, drain: 5) - 4e-4 - 5e-12) < 1e-15)
        #expect(abs(try channel(model, gate: 3, drain: 1) - 3e-4 - 1e-12) < 1e-15)
        #expect(abs(try channel(model, gate: 3, drain: 2) - 4e-4 - 2e-12) < 1e-15)
        // Gate at or under the threshold: the leak alone.
        #expect(abs(try channel(model, gate: 1, drain: 5) - 5e-12) < 1e-18)
        #expect(abs(try channel(model, gate: 0.5, drain: 5) - 5e-12) < 1e-18)
        // A modulation of 0.02 /V lengthens both: 0.4 mA · (1 + 0.1) and 0.3 mA · (1 + 0.02).
        let long = Circuit.Mosfet(.n, threshold: 1, gain: 2e-4, modulation: 0.02)
        #expect(abs(try channel(long, gate: 3, drain: 5) - 4.4e-4 - 5e-12) < 1e-15)
        #expect(abs(try channel(long, gate: 3, drain: 1) - 3.06e-4 - 1e-12) < 1e-15)
        // The drain under the source: the channel works the other way round, the drain doing the source's work. Gate at 3 V and
        // drain at −1 V are 4 V and 1 V from that end, 3 V over: 0.2 (3 · 1 − 1/2) = 0.5 mA, upwards.
        #expect(abs(try channel(model, gate: 3, drain: -1) + 5e-4 + 1e-12) < 1e-15)
        // A p-channel transistor is the same with every voltage turned over.
        let mirrored = Circuit.Mosfet(.p, threshold: -1, gain: 2e-4, modulation: 0.02)
        #expect(abs(try channel(mirrored, gate: -3, drain: -5) + 4.4e-4 + 5e-12) < 1e-15)
        #expect(abs(try channel(mirrored, gate: -3, drain: -1) + 3.06e-4 + 1e-12) < 1e-15)
        #expect(abs(try channel(mirrored, gate: -3, drain: 1) - 5e-4 * 1.02 - 1e-12) < 1e-15)
        #expect(abs(try channel(mirrored, gate: 0, drain: -5) + 5e-12) < 1e-18)
        // The slopes are the curve's own: a step of a microvolt at the gate, at the drain and at the source moves the current by
        // the slope given, below the knee and above it, the right way round and the other.
        for (drain, gate, source) in [(1.0, 3.0, 0.0), (5, 3, 0), (-1, 3, 0), (0.5, 2.5, 1)] {
            for transistor in [long, mirrored] {
                let sign = transistor.channel == .n ? 1.0 : -1.0, at = [sign * drain, sign * gate, sign * source]
                let found = Circuit.channel(transistor, drain: at[0], gate: at[1], source: at[2])
                for (index, slope) in found.slopes.enumerated() {
                    var up = at, down = at
                    (up[index], down[index]) = (at[index] + 1e-6, at[index] - 1e-6)
                    let rise = Circuit.channel(transistor, drain: up[0], gate: up[1], source: up[2]).amperes - Circuit.channel(transistor, drain: down[0], gate: down[1], source: down[2]).amperes
                    #expect(abs(rise / 2e-6 - slope) < 1e-9, "\(drain) \(gate) \(source) \(transistor.channel) \(index): \(rise / 2e-6) and \(slope)")
                }
            }
        }
        #expect(throws: Circuit.Problem("M needs a gain above nought, not 0.0")) { try self.channel(.init(.n, threshold: 1, gain: 0), gate: 3, drain: 5) }
    }

    @Test func anInverterTurnsOverAtHalfItsSupply() throws {
        // Two transistors alike but for their kind, thresholds of 1 V and −1 V: with the input at half the supply the output is at
        // half the supply, and both pass (0.2/2) 1.5² (1 + 0.02 · 2.5) = 0.236 25 mA.
        let middle = try inverter(input: 2.5)
        #expect(abs((middle.voltages["out"] ?? 0) - 2.5) < 1e-6, "\(middle.voltages)")
        #expect(abs((middle.currents["MN"] ?? 0) - 2.3625e-4) < 1e-9 && abs((middle.currents["MP"] ?? 0) + 2.3625e-4) < 1e-9, "\(middle.currents)")
        // A low input gives the supply at the output and a high one the ground, to what the shut transistor leaks; in between the
        // output only falls, and the curve is its own mirror: the output for an input and for 5 V less that input add to 5 V.
        let inputs = stride(from: 0.0, through: 5.0, by: 0.125).map { $0 }
        let outputs = try inputs.map { try inverter(input: $0).voltages["out"] ?? .nan }
        #expect(abs(outputs[0] - 5) < 1e-6 && abs(outputs[40]) < 1e-6 && outputs[8] > 4.999 && outputs[32] < 0.001, "\(outputs)")
        #expect(zip(outputs, outputs.dropFirst()).allSatisfy { $0 >= $1 - 1e-9 })
        #expect(zip(outputs, outputs.reversed()).allSatisfy { abs($0 + $1 - 5) < 1e-6 })
        // Round the middle the output falls steeply: 8 mV at the input move it by more than 0.3 V.
        let (under, over) = (try inverter(input: 2.496).voltages["out"] ?? 0, try inverter(input: 2.504).voltages["out"] ?? 5)
        #expect(under - over > 0.3 && under > 2.5 && over < 2.5, "\(under) \(over)")
        // With shut transistors the supply gives only what they leak.
        #expect(abs(try inverter(input: 0).currents["VDD"] ?? 1) < 1e-10)
    }

    @Test func aNodeBetweenShutTransistorsIsHeldByTheirLeaks() throws {
        // Two shut transistors in a row from 5 V to the ground: nothing but their leaks joins the node between them to anything,
        // and it sits halfway.
        var circuit = Circuit()
        circuit.voltage("VDD", plus: "supply", minus: "0", .constant(5))
        circuit.voltage("VG", plus: "g", minus: "0", .constant(0))
        circuit.mosfet("M1", drain: "supply", gate: "g", source: "mid", .init(.n, threshold: 1, gain: 2e-4))
        circuit.mosfet("M2", drain: "mid", gate: "g", source: "0", .init(.n, threshold: 1, gain: 2e-4))
        let state = try circuit.operatingPoint()
        #expect(abs((state.voltages["mid"] ?? 0) - 2.5) < 1e-6 && abs((state.currents["M1"] ?? 0) - 2.5e-12) < 1e-15, "\(state.voltages)")
    }

    @Test func aBridgeOfDiodesTurnsEitherWayRoundTheSameWayOut() throws {
        // Four diodes between a source and 100 Ω: whichever of the source's ends is the higher, the current goes through one
        // diode, down the load from "out" to "back", and through a second diode home. 12 V less two diodes' drops over 100 Ω.
        func bridge(_ wave: Circuit.Wave) -> Circuit {
            var circuit = Circuit()
            circuit.voltage("V", plus: "p", minus: "n", wave)
            circuit.resistor("RG", "n", "0", ohms: 1e6)
            circuit.diode("D1", anode: "p", cathode: "out")
            circuit.diode("D2", anode: "n", cathode: "out")
            circuit.diode("D3", anode: "back", cathode: "p")
            circuit.diode("D4", anode: "back", cathode: "n")
            circuit.resistor("RL", "out", "back", ohms: 100)
            return circuit
        }
        let forward = try bridge(.constant(12)).operatingPoint(), backward = try bridge(.constant(-12)).operatingPoint()
        func volts(_ state: Circuit.State, _ a: String, _ b: String) -> Double { (state.voltages[a] ?? .nan) - (state.voltages[b] ?? .nan) }
        let (drop, load) = (volts(forward, "p", "out"), forward.currents["RL"] ?? 0)
        #expect(abs(volts(forward, "back", "n") - drop) < 1e-9 && abs(volts(forward, "out", "back") - (12 - 2 * drop)) < 1e-9, "\(forward.voltages)")
        // The drop is the one the diode's exponent has at that current, and the two shut diodes pass their leak backwards.
        #expect(abs(load / (1e-14 * (exp(drop / thermal) - 1) + 1e-12 * drop + (forward.currents["D2"] ?? 1)) - 1) < 1e-9 && drop > 0.77 && drop < 0.78, "\(drop) \(load)")
        #expect((forward.currents["D2"] ?? 0) < 0 && (forward.currents["D2"] ?? -1) > -1.3e-11 && abs(load - (forward.currents["D4"] ?? 0)) < 1e-10)
        #expect(abs(volts(backward, "out", "back") - volts(forward, "out", "back")) < 1e-9 && abs((backward.currents["RL"] ?? 0) - load) < 1e-11)
        #expect(abs((backward.currents["D2"] ?? 0) - load) < 1e-10 && (backward.currents["D1"] ?? 0) < 0)
        // Fed a sine of 10 V and 50 Hz, the load sees both halves the same way up: the second half's top is the first half's,
        // and its current never turns.
        let trace = try bridge(.sine(amplitude: 10, hertz: 50)).transient(step: 2e-5, until: 0.02)
        let through = try #require(trace.currents["RL"])
        #expect(through.allSatisfy { $0 > -1e-10 } && abs((through[..<500].max() ?? 0) - (through[500...].max() ?? 1)) < 1e-9)
        #expect((through.max() ?? 0) > 0.084 && (through.max() ?? 1) < 0.086, "\(through.max() ?? 0)")
    }

    @Test func aSearchThatCannotSettleSaysSo() throws {
        // A source that is no number leaves no voltage that is one, and the search gives up after its 500 steps.
        var circuit = Circuit()
        circuit.current("I", from: "0", to: "a", .constant(.nan))
        circuit.resistor("R", "a", "0", ohms: 10)
        #expect(throws: Circuit.Problem("the circuit's voltages did not settle in 500 steps of the search")) { try circuit.operatingPoint() }
    }
}
