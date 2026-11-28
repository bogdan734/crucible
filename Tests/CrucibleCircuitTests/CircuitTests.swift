import Foundation
import Testing

@testable import CrucibleCircuit

/// Circuits of straight parts at rest: voltages shared, currents summed, and what cannot be solved said plainly.
@Suite struct CircuitTests {
    private func refusal(_ circuit: Circuit) -> String? {
        do {
            _ = try circuit.operatingPoint()
            return nil
        } catch { return error.description }
    }

    @Test func aDividerSharesItsVoltageByItsResistances() throws {
        // 10 V over 1 kΩ and 3 kΩ: 2.5 mA, and 7.5 V at the middle. The current runs down both resistors, and through the source
        // from its minus to its plus: from plus to minus it is −2.5 mA.
        var circuit = Circuit()
        circuit.voltage("V", plus: "top", minus: "0", .constant(10))
        circuit.resistor("R1", "top", "mid", ohms: 1000)
        circuit.resistor("R2", "mid", "0", ohms: 3000)
        let state = try circuit.operatingPoint()
        #expect(state.voltages == ["top": 10, "mid": 7.5, "0": 0] && state.time == 0, "\(state.voltages)")
        #expect(state.currents.count == 3 && state.currents.allSatisfy { abs(abs($0.value) - 0.0025) < 1e-15 }, "\(state.currents)")
        #expect((state.currents["R1"] ?? 0) > 0 && (state.currents["R2"] ?? 0) > 0 && (state.currents["V"] ?? 0) < 0)
    }

    @Test func aBridgeOutOfBalanceSendsItsCurrentAcross() throws {
        // 10 V over two arms, 100 Ω above 200 Ω and 300 Ω above 400 Ω, with 500 Ω between their middles. The two nodes' equations,
        // 17 a − 2 b = 100 and 47 b − 12 a = 200, give a = 204/31 V and b = 184/31 V: 20/31 V across the 500 Ω.
        func bridge(_ lowerRight: Double) throws -> Circuit.State {
            var circuit = Circuit()
            circuit.voltage("V", plus: "top", minus: "0", .constant(10))
            circuit.resistor("R1", "top", "a", ohms: 100)
            circuit.resistor("R2", "a", "0", ohms: 200)
            circuit.resistor("R3", "top", "b", ohms: 300)
            circuit.resistor("R4", "b", "0", ohms: lowerRight)
            circuit.resistor("R5", "a", "b", ohms: 500)
            return try circuit.operatingPoint()
        }
        let state = try bridge(400)
        #expect(abs((state.voltages["a"] ?? 0) - 204.0 / 31) < 1e-12 && abs((state.voltages["b"] ?? 0) - 184.0 / 31) < 1e-12, "\(state.voltages)")
        #expect(abs((state.currents["R5"] ?? 0) - 20.0 / 31 / 500) < 1e-15)
        // What comes down the two upper arms goes down the two lower ones, and all of it through the source.
        let (into, out) = ((state.currents["R1"] ?? 0) + (state.currents["R3"] ?? 0), (state.currents["R2"] ?? 0) + (state.currents["R4"] ?? 0))
        #expect(abs(into - out) < 1e-15 && abs(into + (state.currents["V"] ?? 0)) < 1e-15)
        // In balance, 300 Ω above 600 Ω, nothing crosses.
        #expect(abs(try bridge(600).currents["R5"] ?? 1) < 1e-15)
    }

    @Test func aCurrentSourceDrivesItsCurrentWhateverTheVoltage() throws {
        // 2 mA driven from the ground into a node that 1 kΩ joins to the ground: 2 V there. With a 10 V source behind 4 kΩ as
        // well, the node has (10/4000 + 0.002) / (1/4000 + 1/1000) = 3.6 V: each source's share, added.
        var circuit = Circuit()
        circuit.current("I", from: "0", to: "a", .constant(0.002))
        circuit.resistor("R", "a", "0", ohms: 1000)
        let alone = try circuit.operatingPoint()
        #expect(abs((alone.voltages["a"] ?? 0) - 2) < 1e-12 && alone.currents["I"] == 0.002 && abs((alone.currents["R"] ?? 0) - 0.002) < 1e-15)
        circuit.voltage("V", plus: "top", minus: "0", .constant(10))
        circuit.resistor("R2", "top", "a", ohms: 4000)
        #expect(abs((try circuit.operatingPoint().voltages["a"] ?? 0) - 3.6) < 1e-12)
        // Turned round, the source pulls the node below the ground.
        var pulling = Circuit()
        pulling.current("I", from: "a", to: "0", .constant(0.002))
        pulling.resistor("R", "a", "0", ohms: 1000)
        #expect(abs((try pulling.operatingPoint().voltages["a"] ?? 0) + 2) < 1e-12)
    }

    @Test func atRestACoilIsAWireAndACapacitorAGap() throws {
        // 12 V behind 6 Ω into a coil to the ground: 2 A, and nothing across the coil. Into a capacitor: no current, and all 12 V
        // across it.
        var coil = Circuit()
        coil.voltage("V", plus: "top", minus: "0", .constant(12))
        coil.resistor("R", "top", "a", ohms: 6)
        coil.inductor("L", "a", "0", henries: 0.5)
        let wire = try coil.operatingPoint()
        #expect(abs(wire.voltages["a"] ?? 1) < 1e-12 && abs((wire.currents["L"] ?? 0) - 2) < 1e-12 && abs((wire.currents["V"] ?? 0) + 2) < 1e-12)
        var capacitor = Circuit()
        capacitor.voltage("V", plus: "top", minus: "0", .constant(12))
        capacitor.resistor("R", "top", "a", ohms: 6)
        capacitor.capacitor("C", "a", "0", farads: 1e-6)
        let gap = try capacitor.operatingPoint()
        #expect(abs((gap.voltages["a"] ?? 0) - 12) < 1e-12 && gap.currents["C"] == 0 && abs(gap.currents["R"] ?? 1) < 1e-15)
    }

    @Test func aSourceFollowsItsWave() throws {
        // A switched source gives nothing at time nought and before, and its value after; a sine of 50 Hz is at its top after 5 ms,
        // back at nought after 10 and at its bottom after 15.
        func volts(_ wave: Circuit.Wave, at time: Double) throws -> Double {
            var circuit = Circuit()
            circuit.voltage("V", plus: "a", minus: "0", wave)
            circuit.resistor("R", "a", "0", ohms: 50)
            return try circuit.operatingPoint(at: time).voltages["a"] ?? .nan
        }
        #expect(try volts(.step(5), at: 0) == 0)
        #expect(try volts(.step(5), at: -1) == 0)
        #expect(try volts(.step(5), at: 1e-9) == 5)
        #expect(try volts(.constant(3), at: 7) == 3)
        #expect(abs(try volts(.sine(amplitude: 2, hertz: 50), at: 0.005) - 2) < 1e-12)
        #expect(abs(try volts(.sine(amplitude: 2, hertz: 50), at: 0.010)) < 1e-12)
        #expect(abs(try volts(.sine(amplitude: 2, hertz: 50), at: 0.015) + 2) < 1e-12)
        var circuit = Circuit()
        circuit.voltage("V", plus: "a", minus: "0", .constant(1))
        circuit.resistor("R", "a", "0", ohms: 50)
        #expect(try circuit.operatingPoint(at: 4).time == 4)
        // A current source is told as its wave has it at that time too.
        var driven = Circuit()
        driven.current("I", from: "0", to: "a", .step(0.002))
        driven.resistor("R", "a", "0", ohms: 50)
        #expect(try driven.operatingPoint(at: 1).currents == ["I": 0.002, "R": 0.002])
        #expect(try driven.operatingPoint().currents == ["I": 0, "R": 0])
    }

    @Test func aCircuitThatCannotBeSolvedSaysWhy() throws {
        var circuit = Circuit()
        circuit.voltage("V", plus: "a", minus: "0", .constant(1))
        circuit.resistor("R", "a", "0", ohms: 50)
        // A second part of the same name; parts with nothing to them.
        var twice = circuit
        twice.resistor("R", "a", "0", ohms: 70)
        #expect(refusal(twice) == "two parts are called R")
        for (name, add) in [
            ("R2", { (c: inout Circuit) in c.resistor("R2", "a", "0", ohms: 0) }), ("C1", { $0.capacitor("C1", "a", "0", farads: -1e-6) }),
            ("L1", { $0.inductor("L1", "a", "0", henries: 0) }),
        ] as [(String, (inout Circuit) -> Void)] {
            var bad = circuit
            add(&bad)
            #expect(refusal(bad)?.hasPrefix("\(name) needs a value above nought, not ") == true, "\(name)")
        }
        // Nothing joined to the ground, and no parts at all.
        var adrift = Circuit()
        adrift.voltage("V", plus: "a", minus: "b", .constant(1))
        adrift.resistor("R", "a", "b", ohms: 50)
        #expect(refusal(adrift) == "no part is joined to the ground, the node 0" && refusal(Circuit()) == "no part is joined to the ground, the node 0")
        // A pair of resistors off on their own; two sources that disagree; a node that only a capacitor holds.
        let none = "the circuit has no single answer: a node has no way to the ground for a steady current, or sources contradict each other"
        var loose = circuit
        loose.resistor("R2", "x", "y", ohms: 10)
        #expect(refusal(loose) == none)
        var fight = circuit
        fight.voltage("V2", plus: "a", minus: "0", .constant(2))
        #expect(refusal(fight) == none)
        var hung = circuit
        hung.capacitor("C", "a", "x", farads: 1e-6)
        #expect(refusal(hung) == none)
        // A run through time needs a step and somewhere to go.
        for (step, end) in [(0.0, 1.0), (-1, 1), (1, 0.5)] {
            #expect(throws: Circuit.Problem("a run through time needs a step above nought and an end no sooner than one step, not \(step) s and \(end) s")) {
                try circuit.transient(step: step, until: end)
            }
        }
        #expect(circuit.parts.count == 2 && refusal(circuit) == nil)
    }

    @Test func equationsAreSolvedWhateverTheirOrder() {
        // 2x + y = 5 and x − y = 1; then with a nought where the first pivot would be, so that the rows must change places.
        #expect(LinearSystem.solve([[2, 1], [1, -1]], [5, 1]) == [2, 1])
        #expect(LinearSystem.solve([[0, 1], [1, 1]], [3, 5]) == [2, 3])
        // Three equations, one in thousands and one in millionths: the answer is the same 1, 2, 3 to the last places.
        let found = LinearSystem.solve([[1000, 2000, 3000], [1e-6, -1e-6, 2e-6], [1, 0, -1]], [14000, 5e-6, -2])
        #expect(found.map { zip($0, [1, 2, 3]).allSatisfy { abs($0 - $1) < 1e-12 } } == true, "\(String(describing: found))")
        // The same equation twice has many answers; a row of noughts none; and no equations are solved by no unknowns.
        #expect(LinearSystem.solve([[1, 2], [2, 4]], [3, 6]) == nil && LinearSystem.solve([[1, 2], [0, 0]], [3, 0]) == nil)
        #expect(LinearSystem.solve([], []) == [])
        // Three times the same equation in tenths leaves, of its second row, a crumb of rounding and no equation.
        #expect(LinearSystem.solve([[0.1, 0.7], [0.3, 2.1]], [1, 2]) == nil)
        // Rows are weighed by their own largest numbers: 2x + 1e20 y = 1e20 and x + y = 2 have x = y = 1, which is lost when
        // the 2 is taken for the larger entry and the second row drowned in the first.
        let drowned = LinearSystem.solve([[2, 1e20], [1, 1]], [1e20, 2])
        #expect(drowned.map { abs($0[0] - 1) < 1e-9 && abs($0[1] - 1) < 1e-9 } == true, "\(String(describing: drowned))")
        // A row in thousands of millions of millions is brought up over one in thousandths, and each keeps its own weight: the
        // small row, once the large one's share is taken from it, still counts.
        let weighed = LinearSystem.solve([[1e-4, 1e-3], [1e15, 1e15]], [1.1e-3, 2e15])
        #expect(weighed.map { abs($0[0] - 1) < 1e-9 && abs($0[1] - 1) < 1e-9 } == true, "\(String(describing: weighed))")
        // An equation whose numbers are all a million-millionth is weighed by its own size, and solved.
        #expect(LinearSystem.solve([[2e-12, -1e-12], [1, 0]], [0, 3]).map { abs($0[1] - 6) < 1e-9 } == true)
    }
}
