import Foundation
import Testing

@testable import CrucibleCircuit

/// Gates, flip-flops and the simulator that runs them event by event: truth tables with the unknown level, a carry that ripples, an
/// input taken on a clock's edge, a counter, a race, and what was never set.
@Suite struct LogicSimulatorTests {
    private let levels: [LogicLevel] = [.low, .high, .unknown]

    /// The output of one gate of `kind` for `inputs`, a unit of time after they are set.
    private func output(_ kind: LogicNetlist.Gate, _ inputs: [LogicLevel]) throws -> LogicLevel {
        var netlist = LogicNetlist()
        let names = inputs.indices.map { "in\($0)" }
        try netlist.gate(kind, inputs: names, output: "out")
        var simulator = LogicSimulator(netlist)
        for (name, level) in zip(names, inputs) { try simulator.set(name, to: level) }
        simulator.run(until: 2)
        return try simulator.value(of: "out")
    }

    @Test func gatesFollowTheirTablesAndKnowWhatTheyCannotKnow() throws {
        // Two inputs each low, high or unknown, in that order for the second within the first. A low input settles an AND and a high
        // one an OR whatever the other is; an exclusive OR knows nothing unless it knows both.
        let l = LogicLevel.low, h = LogicLevel.high, x = LogicLevel.unknown
        let tables: [(LogicNetlist.Gate, [LogicLevel])] = [
            (.and, [l, l, l, l, h, x, l, x, x]), (.or, [l, h, x, h, h, h, x, h, x]), (.nand, [h, h, h, h, l, x, h, x, x]),
            (.nor, [h, l, x, l, l, l, x, l, x]), (.xor, [l, h, x, h, l, x, x, x, x]), (.xnor, [h, l, x, l, h, x, x, x, x]),
        ]
        for (kind, table) in tables {
            var found: [LogicLevel] = []
            for first in levels { for second in levels { found.append(try output(kind, [first, second])) } }
            #expect(found == table, "\(kind)")
        }
        #expect(try levels.map { try output(.not, [$0]) } == [h, l, x])
        // Three inputs: an AND wants all three, an exclusive OR tells whether an odd number are high.
        let (all, odd, even) = (try output(.and, [h, h, h]), try output(.xor, [h, h, h]), try output(.xor, [h, h, l]))
        #expect(all == h && odd == h && even == l)
        // A multiplexer passes its second input when the first, its select, is low, and its third when it is high; with the select
        // unknown it still knows the answer when both are the same.
        let picks: [([LogicLevel], LogicLevel)] = [([l, h, l], h), ([h, h, l], l), ([x, h, l], x), ([x, h, h], h), ([l, x, h], x), ([h, x, h], h)]
        for (inputs, wanted) in picks { #expect(try output(.mux, inputs) == wanted, "\(inputs)") }
    }

    /// A full adder of five gates on the wires a, b and carry in, with the given names' ends.
    private func fullAdder(_ netlist: inout LogicNetlist, _ bit: Int, carryIn: String, carryOut: String) throws {
        try netlist.gate(.xor, inputs: ["a\(bit)", "b\(bit)"], output: "p\(bit)")
        try netlist.gate(.xor, inputs: ["p\(bit)", carryIn], output: "s\(bit)")
        try netlist.gate(.and, inputs: ["a\(bit)", "b\(bit)"], output: "g\(bit)")
        try netlist.gate(.and, inputs: ["p\(bit)", carryIn], output: "t\(bit)")
        try netlist.gate(.or, inputs: ["g\(bit)", "t\(bit)"], output: carryOut)
    }

    @Test func anAddersCarryRipplesThroughItsBits() throws {
        // Four full adders in a row, every gate a unit of time. 15 + 0 has settled; then b becomes 1, and the carry has to run
        // the whole length, two gates through each bit: the carry out rises 8 units after b did, and nothing moves after that.
        // The sum is 0 with a carry: 16.
        var netlist = LogicNetlist()
        for bit in 0..<4 { try fullAdder(&netlist, bit, carryIn: bit == 0 ? "c0" : "c\(bit)", carryOut: "c\(bit + 1)") }
        var simulator = LogicSimulator(netlist)
        try simulator.set("c0", to: .low)
        for bit in 0..<4 {
            try simulator.set("a\(bit)", to: .high)
            try simulator.set("b\(bit)", to: .low)
        }
        simulator.run(until: 100)
        #expect(try (0..<4).map { try simulator.value(of: "s\($0)") } == [.high, .high, .high, .high])
        let carry = try simulator.value(of: "c4")
        #expect(carry == .low && simulator.time == 100)
        try simulator.set("b0", to: .high)
        simulator.run(until: 200)
        #expect(try (0..<4).map { try simulator.value(of: "s\($0)") } == [.low, .low, .low, .low])
        let risen = try #require(try simulator.changes(of: "c4").last)
        #expect(risen.level == .high && risen.time == 108 && simulator.lastChange == 108)
        // 5 + 6 = 11: 1011.
        var sum = LogicSimulator(netlist)
        try sum.set("c0", to: .low)
        for bit in 0..<4 {
            try sum.set("a\(bit)", to: 5 >> bit & 1 == 1 ? .high : .low)
            try sum.set("b\(bit)", to: 6 >> bit & 1 == 1 ? .high : .low)
        }
        sum.run(until: 50)
        #expect(try (0..<5).map { try sum.value(of: $0 < 4 ? "s\($0)" : "c4") } == [.high, .high, .low, .high, .low])
    }

    @Test func aFlipFlopTakesItsInputOnTheClocksRisingEdge() throws {
        // d rises at 3 while the clock is low: q does not move. The clock rises at 10 and q follows 2 later, the flip-flop's delay.
        // d falls at 13 and the clock falls at 15: q still holds. The next edge, at 20, takes the low.
        var netlist = LogicNetlist()
        try netlist.flipFlop(d: "d", clock: "clock", q: "q", delay: 2)
        var simulator = LogicSimulator(netlist)
        try simulator.set("clock", to: .low)
        try simulator.set("d", to: .low)
        try simulator.set("d", to: .high, at: 3)
        try simulator.set("clock", to: .high, at: 10)
        try simulator.set("d", to: .low, at: 13)
        try simulator.set("clock", to: .low, at: 15)
        try simulator.set("clock", to: .high, at: 20)
        simulator.run(until: 9)
        #expect(try simulator.value(of: "q") == .unknown)
        simulator.run(until: 30)
        let seen = try simulator.changes(of: "q")
        #expect(seen.map(\.time) == [12, 22] && seen.map(\.level) == [.high, .low], "\(seen)")
    }

    @Test func aFlipFlopIsResetAndHeld() throws {
        // A reset line puts q low at once, whatever the clock, and keeps it low while it is high; with the enable low the clock's
        // edges change nothing.
        var netlist = LogicNetlist()
        try netlist.flipFlop(d: "d", clock: "clock", q: "q", reset: "reset", enable: "enable")
        var simulator = LogicSimulator(netlist)
        for (wire, level) in [("clock", LogicLevel.low), ("d", .high), ("enable", .high), ("reset", .high)] { try simulator.set(wire, to: level) }
        try simulator.clock("clock", period: 10, until: 100)
        try simulator.set("reset", to: .low, at: 12)
        try simulator.set("enable", to: .low, at: 22)
        try simulator.set("d", to: .low, at: 24)
        try simulator.set("enable", to: .high, at: 42)
        simulator.run(until: 4)
        #expect(try simulator.value(of: "q") == .low)
        simulator.run(until: 100)
        // Held low through the edge at 5, set by the edge at 15, held through 25 and 35 with the enable low, cleared by the edge at 45.
        let seen = try simulator.changes(of: "q")
        #expect(seen.map(\.time) == [1, 16, 46] && seen.map(\.level) == [.low, .high, .low], "\(seen)")
    }

    @Test func onlyACleanRisingEdgeClocksAFlipFlop() throws {
        // A clock that is high the first time it is known has not been seen to rise: the flip-flop still knows nothing. A real edge,
        // at 14, takes the high. Later the reset line stops being known while the clock is high: that is no edge either, and the low
        // now waiting on d is not taken.
        var netlist = LogicNetlist()
        try netlist.flipFlop(d: "d", clock: "clock", q: "q", reset: "reset")
        var simulator = LogicSimulator(netlist)
        try simulator.set("d", to: .high)
        try simulator.set("reset", to: .low)
        try simulator.set("clock", to: .high)
        simulator.run(until: 10)
        #expect(try simulator.value(of: "q") == .unknown)
        try simulator.set("clock", to: .low, at: 12)
        try simulator.set("clock", to: .high, at: 14)
        try simulator.set("d", to: .low, at: 16)
        try simulator.set("reset", to: .unknown, at: 18)
        simulator.run(until: 30)
        let seen = try simulator.changes(of: "q")
        #expect(seen.map(\.time) == [15] && seen.map(\.level) == [.high], "\(seen)")
        // An input put at the level it has is no change: nothing is noted and nothing wakes.
        try simulator.set("d", to: .low, at: 32)
        simulator.run(until: 40)
        let input = try simulator.changes(of: "d")
        #expect(input.map(\.time) == [0, 16] && simulator.lastChange == 18 && simulator.time == 40)
    }

    @Test func aCounterCounts() throws {
        // Three flip-flops, each toggled when all the bits below it are high: after a reset the count goes 1, 2, … 7, 0, 1, one a
        // clock, read just before each next rising edge.
        var netlist = LogicNetlist()
        try netlist.gate(.not, inputs: ["q0"], output: "d0")
        try netlist.gate(.xor, inputs: ["q1", "q0"], output: "d1")
        try netlist.gate(.and, inputs: ["q0", "q1"], output: "both")
        try netlist.gate(.xor, inputs: ["q2", "both"], output: "d2")
        for bit in 0..<3 { try netlist.flipFlop(d: "d\(bit)", clock: "clock", q: "q\(bit)", reset: "reset") }
        var simulator = LogicSimulator(netlist)
        try simulator.set("clock", to: .low)
        try simulator.set("reset", to: .high)
        try simulator.set("reset", to: .low, at: 2)
        try simulator.clock("clock", period: 10, until: 100)
        var counts: [Int] = []
        for edge in 1...9 {
            simulator.run(until: Double(edge) * 10 + 4)
            counts.append(try (0..<3).reduce(0) { try simulator.value(of: "q\($1)") == .high ? $0 | 1 << $1 : $0 })
        }
        #expect(counts == [1, 2, 3, 4, 5, 6, 7, 0, 1])
    }

    @Test func aRaceShowsAsAShortPulse() throws {
        // a AND NOT a is never true, but the inverter is 3 units late: when a rises the AND sees both high for those 3 units and,
        // a unit later, shows it. The pulse is there from 11 to 14.
        var netlist = LogicNetlist()
        try netlist.gate(.not, inputs: ["a"], output: "inverted", delay: 3)
        try netlist.gate(.and, inputs: ["a", "inverted"], output: "never")
        var simulator = LogicSimulator(netlist)
        try simulator.set("a", to: .low)
        try simulator.set("a", to: .high, at: 10)
        simulator.run(until: 50)
        let seen = try simulator.changes(of: "never")
        #expect(seen.map(\.time) == [1, 11, 14] && seen.map(\.level) == [.low, .high, .low], "\(seen)")
    }

    @Test func whatWasNeverSetStaysUnknown() throws {
        // A flip-flop with no reset does not know what it holds until a clock has put something known in it; an inverter fed from it
        // knows no more. An AND with a low input does not care.
        var netlist = LogicNetlist()
        try netlist.flipFlop(d: "d", clock: "clock", q: "q")
        try netlist.gate(.not, inputs: ["q"], output: "inverted")
        try netlist.gate(.and, inputs: ["q", "off"], output: "masked")
        var simulator = LogicSimulator(netlist)
        try simulator.set("off", to: .low)
        try simulator.set("clock", to: .low)
        simulator.run(until: 20)
        let (held, inverted, masked) = (try simulator.value(of: "q"), try simulator.value(of: "inverted"), try simulator.value(of: "masked"))
        #expect(held == .unknown && inverted == .unknown && masked == .low)
        // A clock's edge with the input unknown leaves it unknown; with the input set it is known a delay later.
        try simulator.clock("clock", period: 10, until: 60)
        try simulator.set("d", to: .high, at: 32)
        simulator.run(until: 30)
        #expect(try simulator.value(of: "q") == .unknown)
        simulator.run(until: 60)
        let known = try simulator.value(of: "inverted")
        #expect(known == .low)
    }

    @Test func aNetlistThatCannotBeIsRefused() throws {
        var netlist = LogicNetlist()
        try netlist.gate(.and, inputs: ["a", "b"], output: "out")
        #expect(throws: LogicNetlist.Problem("the wire out is driven twice")) { try netlist.gate(.or, inputs: ["a", "b"], output: "out") }
        #expect(throws: LogicNetlist.Problem("the wire out is driven twice")) { try netlist.flipFlop(d: "a", clock: "b", q: "out") }
        #expect(throws: LogicNetlist.Problem("a not gate takes 1 input, not 2")) { try netlist.gate(.not, inputs: ["a", "b"], output: "c") }
        #expect(throws: LogicNetlist.Problem("a mux gate takes 3 inputs, not 2")) { try netlist.gate(.mux, inputs: ["a", "b"], output: "c") }
        #expect(throws: LogicNetlist.Problem("a xor gate takes 2 inputs or more, not 1")) { try netlist.gate(.xor, inputs: ["a"], output: "c") }
        #expect(throws: LogicNetlist.Problem("a gate's delay is above 0, not 0.0")) { try netlist.gate(.and, inputs: ["a", "b"], output: "c", delay: 0) }
        var simulator = LogicSimulator(netlist)
        #expect(throws: LogicNetlist.Problem("there is no wire nowhere")) { try simulator.value(of: "nowhere") }
        #expect(throws: LogicNetlist.Problem("there is no wire nowhere")) { try simulator.set("nowhere", to: .high) }
        #expect(throws: LogicNetlist.Problem("the wire out is driven inside the netlist: it cannot be set")) { try simulator.set("out", to: .high) }
        try simulator.set("a", to: .high, at: 5)
        simulator.run(until: 10)
        #expect(throws: LogicNetlist.Problem("the time 3.0 is past: the simulator is at 10.0")) { try simulator.set("a", to: .low, at: 3) }
    }
}
