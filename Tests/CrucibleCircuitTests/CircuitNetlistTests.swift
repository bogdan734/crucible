import Foundation
import Testing

@testable import CrucibleCircuit

/// A circuit written as lines of words becomes the circuit built part by part.
@Suite struct CircuitNetlistTests {
    private func refusal(_ text: String) -> String? {
        do {
            _ = try CircuitNetlist.circuit(text)
            return nil
        } catch { return error.description }
    }

    @Test func eachLineIsAPartBetweenItsNodes() throws {
        // A resistor, a capacitor and a coil between two nodes; sources with their plus, or the node they drive from, first.
        var wanted = Circuit()
        wanted.voltage("V1", plus: "top", minus: "0", .constant(10))
        wanted.resistor("R1", "top", "mid", ohms: 1000)
        wanted.resistor("R2", "mid", "0", ohms: 3000)
        wanted.capacitor("C1", "mid", "0", farads: 1e-7)
        wanted.inductor("L1", "top", "far", henries: 0.002)
        wanted.current("I1", from: "0", to: "far", .constant(0.001))
        let found = try CircuitNetlist.circuit(
            """
            V1 top 0 10
            R1 top mid 1k
            R2 mid 0 3k
            C1 mid 0 100n
            L1 top far 2m
            I1 0 far 1m
            """)
        #expect(found == wanted)
        #expect(abs((try found.operatingPoint().voltages["mid"] ?? 0) - 7.5) < 1e-12)
        // Small letters do as well, and a name is kept as it was written.
        #expect(try CircuitNetlist.circuit("v1 top 0 10\nr1 top mid 1K\nr2 mid 0 3K").operatingPoint().currents.keys.sorted() == ["r1", "r2", "v1"])
    }

    @Test func linesArePartedByEndsOrSemicolonsAndNotesAreLeftOut() throws {
        var wanted = Circuit()
        wanted.voltage("V1", plus: "a", minus: "0", .constant(5))
        wanted.resistor("R1", "a", "0", ohms: 50)
        // On one line; with blank lines, notes after a star or a hash, tabs, and the ground by its other name.
        #expect(try CircuitNetlist.circuit("V1 a 0 5; R1 a 0 50") == wanted)
        let noted = try CircuitNetlist.circuit(
            """
            * a source and its load

            V1 a GND 5      # five volts; no more
            \tR1\ta gnd 50 * ohms
            ;
            """)
        #expect(noted == wanted)
        #expect(try CircuitNetlist.circuit("") == Circuit() && CircuitNetlist.circuit("* nothing here") == Circuit())
    }

    @Test func aSourceIsSteadySwitchedOrASine() throws {
        var wanted = Circuit()
        wanted.voltage("V1", plus: "a", minus: "0", .constant(5))
        wanted.voltage("V2", plus: "b", minus: "0", .constant(-3))
        wanted.voltage("V3", plus: "c", minus: "0", .step(12))
        wanted.voltage("V4", plus: "d", minus: "0", .sine(amplitude: 10, hertz: 50))
        wanted.current("I1", from: "0", to: "a", .step(0.002))
        wanted.current("I2", from: "0", to: "b", .sine(amplitude: 0.5, hertz: 1000))
        let found = try CircuitNetlist.circuit("V1 a 0 5; V2 b 0 dc -3; V3 c 0 step 12; V4 d 0 sine 10 50; I1 0 a STEP 2m; I2 0 b Sine 500m 1k")
        #expect(found == wanted)
    }

    @Test func numbersTakeTheirLetters() {
        let pairs: [(String, Double)] = [
            ("4.7k", 4700), ("100n", 1e-7), ("1meg", 1e6), ("2.2u", 2.2e-6), ("2.2µ", 2.2e-6), ("2.2μ", 2.2e-6), ("10m", 0.01), ("3p", 3e-12), ("5f", 5e-15),
            ("2g", 2e9), ("1t", 1e12), ("1e-3", 0.001), ("-5", -5), ("1K", 1000), ("1MEG", 1e6), ("1M", 0.001), ("0", 0), ("2.5e3k", 2.5e6), (".5", 0.5),
        ]
        for (word, wanted) in pairs {
            let found = CircuitNetlist.value(word)
            #expect(found.map { abs($0 / (wanted == 0 ? 1 : wanted) - (wanted == 0 ? 0 : 1)) < 1e-12 } == true, "\(word): \(String(describing: found))")
        }
        for word in ["", "k", "abc", "1x", "1kk", "meg", "1e400", "nan", "inf", "infk", "1e400m", "1 k", "--1"] { #expect(CircuitNetlist.value(word) == nil, "\(word)") }
    }

    @Test func aDiodeAndATransistorTakeTheirNumbersByName() throws {
        // A diode as it comes, and one with its saturation current and emission factor given.
        var soft = Circuit.Diode()
        (soft.saturation, soft.emission) = (1e-12, 2)
        var wanted = Circuit()
        wanted.diode("D1", anode: "a", cathode: "k")
        wanted.diode("D2", anode: "k", cathode: "0", soft)
        wanted.mosfet("M1", drain: "d", gate: "g", source: "0", .init(.n, threshold: 1, gain: 2e-4))
        wanted.mosfet("M2", drain: "d", gate: "g", source: "s", .init(.p, threshold: -1, gain: 2e-4, modulation: 0.02))
        let found = try CircuitNetlist.circuit("D1 a k; D2 k 0 n=2 is=1p; M1 d g 0 nmos vt=1 k=200u; M2 d g s PMOS K=200u lambda=20m VT=-1")
        #expect(found == wanted)
        // An inverter of two transistors alike turns over at half its supply.
        let inverter = try CircuitNetlist.circuit(
            """
            VDD supply 0 5
            VIN in 0 2.5
            MP out in supply pmos vt=-1 k=200u lambda=0.02
            MN out in 0 nmos vt=1 k=200u lambda=0.02
            """)
        #expect(abs((try inverter.operatingPoint().voltages["out"] ?? 0) - 2.5) < 1e-6)
    }

    @Test func aLineThatIsNoPartIsRefused() {
        for line in [
            "Q1 a b c", "R1 a b", "R1 a b 1k 2k", "R1 a b lots", "C1 a b", "L1 a", "V1 a 0", "V1 a 0 step", "V1 a 0 sine 10", "V1 a 0 sine 10 50 3", "V1 a 0 ramp 5",
            "V1 a 0 dc", "I1 a 0 five", "D1 a", "D1 a k is", "D1 a k is=", "D1 a k is=lots", "D1 a k is==1p", "D1 a k =1p", "D1 a k vt=1", "D1 a k n=1 n=2", "M1 d g s", "M1 d g s nmos",
            "M1 d g s nmos vt=1", "M1 d g s nmos k=1m", "M1 d g s cmos vt=1 k=1m", "M1 d g s nmos vt=1 k=1m is=1", "M1 d g nmos vt=1 k=1m", "1k a b",
        ] {
            #expect(refusal("V0 x 0 1\n\(line)") == "line 2 is no part of a circuit: \(line)", "\(line): \(refusal(line) ?? "taken")")
        }
        // The line is counted among all the lines, the blank ones and the notes too.
        #expect(refusal("* note\n\nR1 a b\n") == "line 3 is no part of a circuit: R1 a b")
        #expect(refusal("R1 a 0 1k;  R2 a ;R3 a 0 1k") == "line 1 is no part of a circuit: R2 a")
    }
}
