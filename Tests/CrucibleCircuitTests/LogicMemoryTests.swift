import Foundation
import Testing

@testable import CrucibleCircuit

/// Constants, memories and buses in the logic simulator, and the longest way a change takes through a netlist.
@Suite struct LogicMemoryTests {
    private func bus(_ name: String, _ width: Int) -> [String] { (0..<width).map { "\(name)\($0)" } }

    @Test func aConstantHoldsItsLevelFromTheStart() throws {
        // A tie to the supply is high from time 0 without being set, and an inverter on it is low a delay later.
        var netlist = LogicNetlist()
        try netlist.constant("supply", .high)
        try netlist.gate(.not, inputs: ["supply"], output: "ground")
        var simulator = LogicSimulator(netlist)
        simulator.run(until: 5)
        let (supply, ground) = (try simulator.changes(of: "supply"), try simulator.changes(of: "ground"))
        #expect(supply.map(\.time) == [0] && supply.map(\.level) == [.high] && ground.map(\.time) == [1] && ground.map(\.level) == [.low])
        #expect(throws: LogicNetlist.Problem("the wire supply is driven inside the netlist: it cannot be set")) { try simulator.set("supply", to: .low) }
    }

    @Test func aReadOnlyMemoryShowsTheWordItsAddressPicks() throws {
        // Three words of four bits, read two units after the address settles. Past the last word it shows nought; with a bit of
        // the address not known it knows nothing.
        var netlist = LogicNetlist()
        try netlist.rom(address: bus("a", 2), data: bus("d", 4), words: [5, 10, 15], delay: 2)
        var simulator = LogicSimulator(netlist)
        try simulator.set("a0", to: .high)
        simulator.run(until: 10)
        #expect(try simulator.number(on: bus("d", 4)) == nil)
        try simulator.set("a1", to: .low)
        simulator.run(until: 11)
        #expect(try simulator.number(on: bus("d", 4)) == nil)
        simulator.run(until: 12)
        #expect(try simulator.number(on: bus("d", 4)) == 10)
        try simulator.set(bus("a", 2), to: 2)
        simulator.run(until: 20)
        #expect(try simulator.number(on: bus("d", 4)) == 15 && simulator.number(on: bus("a", 2)) == 2)
        try simulator.set(bus("a", 2), to: 3)
        simulator.run(until: 30)
        #expect(try simulator.number(on: bus("d", 4)) == 0)
        try simulator.set(bus("a", 2), to: 0)
        simulator.run(until: 40)
        #expect(try simulator.number(on: bus("d", 4)) == 5)
    }

    @Test func aMemoryIsWrittenOnItsClocksRisingEdge() throws {
        // Four words of four bits. Nothing is known in it at first. With the write line high the clock's edge at 10 puts 9 in word
        // 2, and the output shows it a unit later; with the line low the next edge changes nothing; word 1 was never written.
        var netlist = LogicNetlist()
        try netlist.ram(address: bus("a", 2), dataIn: bus("in", 4), dataOut: bus("out", 4), write: "write", clock: "clock")
        var simulator = LogicSimulator(netlist)
        let out = bus("out", 4)
        try simulator.set("clock", to: .low)
        try simulator.set("write", to: .high)
        try simulator.set(bus("a", 2), to: 2)
        try simulator.set(bus("in", 4), to: 9)
        simulator.run(until: 9)
        #expect(try simulator.number(on: out) == nil)
        try simulator.set("clock", to: .high, at: 10)
        simulator.run(until: 10.5)
        #expect(try simulator.number(on: out) == nil)
        simulator.run(until: 11)
        #expect(try simulator.number(on: out) == 9)
        try simulator.set("clock", to: .low, at: 15)
        try simulator.set("write", to: .low, at: 16)
        try simulator.set(bus("in", 4), to: 5, at: 16)
        try simulator.set("clock", to: .high, at: 20)
        simulator.run(until: 25)
        #expect(try simulator.number(on: out) == 9)
        try simulator.set(bus("a", 2), to: 1)
        simulator.run(until: 30)
        #expect(try simulator.number(on: out) == nil)
        // A falling edge writes nothing, whatever the write line says.
        try simulator.set("write", to: .high, at: 31)
        try simulator.set("clock", to: .low, at: 32)
        simulator.run(until: 35)
        #expect(try simulator.number(on: out) == nil)
        // The next rising edge puts the 5 in word 1; word 2 still has its 9.
        try simulator.set("clock", to: .high, at: 40)
        simulator.run(until: 45)
        #expect(try simulator.number(on: out) == 5)
        try simulator.set(bus("a", 2), to: 2)
        simulator.run(until: 50)
        #expect(try simulator.number(on: out) == 9)
    }

    @Test func aWriteThatIsNotKnownSpoilsWhatItMayHaveTouched() throws {
        // Words 0 and 1 hold 3 and 6. An edge with the write line not known may or may not have written word 0: it is not known any
        // more, and word 1 still is. An edge with the write line high and the address not known may have written any word.
        var netlist = LogicNetlist()
        try netlist.ram(address: ["a"], dataIn: bus("in", 4), dataOut: bus("out", 4), write: "write", clock: "clock")
        var simulator = LogicSimulator(netlist)
        let out = bus("out", 4)
        try simulator.set("clock", to: .low)
        try simulator.set("write", to: .high)
        for (word, number) in [(0, 3), (1, 6)] {
            let start = Double(word) * 10
            try simulator.set("a", to: word == 1 ? .high : .low, at: start)
            try simulator.set(bus("in", 4), to: UInt64(number), at: start)
            try simulator.set("clock", to: .high, at: start + 4)
            try simulator.set("clock", to: .low, at: start + 8)
        }
        simulator.run(until: 20)
        #expect(try simulator.number(on: out) == 6)
        try simulator.set("a", to: .low, at: 20)
        try simulator.set("write", to: .unknown, at: 21)
        try simulator.set("clock", to: .high, at: 24)
        try simulator.set("clock", to: .low, at: 28)
        simulator.run(until: 30)
        #expect(try simulator.number(on: out) == nil)
        try simulator.set("a", to: .high, at: 30)
        simulator.run(until: 35)
        #expect(try simulator.number(on: out) == 6)
        try simulator.set("write", to: .high, at: 36)
        try simulator.set("a", to: .unknown, at: 36)
        try simulator.set("clock", to: .high, at: 40)
        try simulator.set("a", to: .high, at: 45)
        simulator.run(until: 50)
        #expect(try simulator.number(on: out) == nil)
        // A clock that is high the first time it is known has not been seen to rise: nothing is written.
        var fresh = LogicSimulator(netlist)
        try fresh.set("write", to: .high)
        try fresh.set("a", to: .low)
        try fresh.set(bus("in", 4), to: 7)
        try fresh.set("clock", to: .high, at: 5)
        fresh.run(until: 20)
        #expect(try fresh.number(on: out) == nil)
        // A memory takes words as wide as it gives.
        #expect(throws: LogicNetlist.Problem("a memory takes words as wide as it gives: 3 bits in, 4 out")) {
            try netlist.ram(address: ["b"], dataIn: bus("x", 3), dataOut: bus("y", 4), write: "w", clock: "c")
        }
    }

    @Test func theLongestPathIsWhatAClocksPeriodMustOutlast() throws {
        // The ripple adder of four bits: the first bit's propagate, then an AND and an OR for each bit's carry: 1 + 2 · 4 = 9.
        var adder = LogicNetlist()
        for bit in 0..<4 {
            try adder.gate(.xor, inputs: ["a\(bit)", "b\(bit)"], output: "p\(bit)")
            try adder.gate(.xor, inputs: ["p\(bit)", "c\(bit)"], output: "s\(bit)")
            try adder.gate(.and, inputs: ["a\(bit)", "b\(bit)"], output: "g\(bit)")
            try adder.gate(.and, inputs: ["p\(bit)", "c\(bit)"], output: "t\(bit)")
            try adder.gate(.or, inputs: ["g\(bit)", "t\(bit)"], output: "c\(bit + 1)")
        }
        #expect(try adder.longestPath() == 9)
        // From a flip-flop that answers in 2, through a memory read in 3 and an inverter of 1.5, back to a flip-flop: 6.5. A tie
        // to the supply adds nothing of its own.
        var loop = LogicNetlist()
        try loop.flipFlop(d: "next", clock: "clock", q: "state", delay: 2)
        try loop.rom(address: ["state"], data: ["word"], words: [1, 0], delay: 3)
        try loop.gate(.not, inputs: ["word"], output: "next", delay: 1.5)
        try loop.constant("supply", .high)
        try loop.gate(.and, inputs: ["supply", "word"], output: "same")
        #expect(try loop.longestPath() == 6.5)
        var tied = LogicNetlist()
        try tied.constant("supply", .high)
        try tied.gate(.not, inputs: ["supply"], output: "ground")
        #expect(try tied.longestPath() == 1)
        var written = LogicNetlist()
        try written.flipFlop(d: "d", clock: "clock", q: "address")
        try written.ram(address: ["address"], dataIn: ["d"], dataOut: ["read"], write: "write", clock: "clock", delay: 4)
        #expect(try written.longestPath() == 5)
        // Gates in a ring have no longest way.
        var ring = LogicNetlist()
        try ring.gate(.not, inputs: ["a"], output: "b")
        try ring.gate(.not, inputs: ["b"], output: "a")
        #expect(throws: LogicNetlist.Problem("the gates make a loop through the wire a")) { try ring.longestPath() }
    }
}
