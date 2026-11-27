import Foundation
import Testing

@testable import CrucibleCircuit

/// The parts made of gates, and the eight-bit processor made of them running its programs in the logic simulator.
@Suite struct EightBitTests {
    /// The numbers on `outputs` once `inputs` have been set and everything has settled.
    private func settled(_ netlist: LogicNetlist, _ inputs: [([String], UInt64)], _ outputs: [String]) throws -> UInt64? {
        var simulator = LogicSimulator(netlist)
        for (bus, number) in inputs { try simulator.set(bus, to: number) }
        simulator.run(until: 100)
        return try simulator.number(on: outputs)
    }

    @Test func theAdderAddsEveryPairOfFourBits() throws {
        var netlist = LogicNetlist()
        let (a, b) = (LogicParts.bus("a", 4), LogicParts.bus("b", 4))
        let sum = try LogicParts.adder(&netlist, "add", a: a, b: b, carryIn: "carry")
        #expect(sum.sum == ["add.s0", "add.s1", "add.s2", "add.s3"] && sum.carryOut == "add.c4" && LogicParts.bus("x", 2) == ["x0", "x1"])
        for first in 0..<16 {
            for second in 0..<16 {
                for carry in 0..<2 {
                    let found = try settled(netlist, [(a, UInt64(first)), (b, UInt64(second)), (["carry"], UInt64(carry))], sum.sum + [sum.carryOut])
                    #expect(found == UInt64(first + second + carry), "\(first) + \(second) + \(carry)")
                }
            }
        }
        // One more than a number of four bits, the sixteenth being nought again.
        var counting = LogicNetlist()
        try counting.constant("one", .high)
        let next = try LogicParts.incrementer(&counting, "inc", a: a, one: "one")
        for number in 0..<16 { #expect(try settled(counting, [(a, UInt64(number))], next) == UInt64((number + 1) % 16)) }
    }

    @Test func theSmallPartsDoWhatTheirNamesSay() throws {
        // A multiplexer passes one of two buses; a decoder raises the one output of its inputs' number; a gate on each pair of bits.
        var netlist = LogicNetlist()
        let (a, b) = (LogicParts.bus("a", 4), LogicParts.bus("b", 4))
        let picked = try LogicParts.mux(&netlist, "pick", select: "select", whenLow: a, whenHigh: b)
        let decoded = try LogicParts.decoder(&netlist, "which", inputs: Array(a[0..<3]))
        let masked = try LogicParts.bitwise(&netlist, "mask", .and, a: a, b: b)
        #expect(decoded.count == 8 && picked == LogicParts.bus("pick.y", 4))
        #expect(try settled(netlist, [(a, 5), (b, 12), (["select"], 0)], picked) == 5 && settled(netlist, [(a, 5), (b, 12), (["select"], 1)], picked) == 12)
        for number in 0..<8 { #expect(try settled(netlist, [(a, UInt64(number))], decoded) == UInt64(1 << number), "\(number)") }
        #expect(try settled(netlist, [(a, 5), (b, 12)], masked) == 4)
        // A register takes its bus on the clock's edge.
        var held = LogicNetlist()
        let stored = try LogicParts.register(&held, "r", d: a, clock: "clock", reset: "reset", enable: "enable")
        var simulator = LogicSimulator(held)
        for (wire, level) in [("clock", LogicLevel.low), ("reset", .low), ("enable", .high)] { try simulator.set(wire, to: level) }
        try simulator.set(a, to: 11)
        try simulator.set("clock", to: .high, at: 5)
        simulator.run(until: 10)
        #expect(try simulator.number(on: stored) == 11 && stored == LogicParts.bus("r.q", 4))
    }

    @Test func aProgramIsReadFromItsText() throws {
        // A command to a line, names for the lines jumped to, comments after a semicolon; the operation in the high four bits.
        let program = try EightBit.assemble("""
                    ldi 7        ; start
            again:  sbi 1
                    jz done
                    jmp again
            done:   out
                    hlt
            """)
        #expect(program == [0x207, 0x701, 0xC04, 0xB01, 0xE00, 0xF00])
        #expect(try EightBit.assemble("LDA 200\n\n  ; nothing here\nSTA 0xC9".replacingOccurrences(of: "0xC9", with: "201")) == [0x1C8, 0x3C9])
        #expect(throws: EightBit.Problem("no such command: mul 3")) { try EightBit.assemble("mul 3") }
        #expect(throws: EightBit.Problem("no such command: add 1 2")) { try EightBit.assemble("add 1 2") }
        #expect(throws: EightBit.Problem("jmp nowhere: the operand is a number from 0 to 255 or a command's name")) { try EightBit.assemble("jmp nowhere") }
        #expect(throws: EightBit.Problem("ldi 256: the operand is a number from 0 to 255 or a command's name")) { try EightBit.assemble("ldi 256") }
        #expect(throws: EightBit.Problem("the program has 257 commands: 256 fit")) { try EightBit(program: [UInt64](repeating: 0, count: 257)) }
    }

    private static let multiply = """
                ldi 0
                sta 200      ; the product
                ldi 6
                sta 201      ; how many sevens are left to add
        loop:   lda 201
                jz done
                sbi 1
                sta 201
                lda 200
                adi 7
                sta 200
                jmp loop
        done:   lda 200
                out
                hlt
        """

    @Test func sixSevensAreAddedInFiftySixClocks() throws {
        // Four commands to start, eight for each of the six sevens, two to find nothing left, and two to show the product: the
        // 56th clock puts 42 on the output, and the processor then stands on its halt, the counter at the last command, 14.
        var processor = try EightBit(program: try EightBit.assemble(Self.multiply))
        #expect(processor.counter == 0 && processor.accumulator == 0 && processor.output == 0 && !processor.halted)
        processor.run(cycles: 55)
        #expect(processor.output == 0 && processor.accumulator == 42 && processor.counter == 13 && !processor.halted)
        processor.run(cycles: 1)
        #expect(processor.output == 42 && processor.counter == 14 && processor.halted)
        processor.run(cycles: 20)
        #expect(processor.output == 42 && processor.counter == 14 && processor.halted)
    }

    @Test func theNumbersOfFibonacciStopAtTheCarry() throws {
        // 1 and 1, then each the sum of the two before, shown as they come: 2, 3, 5, … 233. The next, 377, does not fit eight bits:
        // the sum carries, and the processor halts with 233 still shown.
        var processor = try EightBit(program: try EightBit.assemble("""
                    ldi 1
                    sta 200
                    sta 201
            loop:   lda 200
                    add 201
                    jc done
                    sta 202
                    out
                    lda 201
                    sta 200
                    lda 202
                    sta 201
                    jmp loop
            done:   hlt
            """))
        var shown: [UInt64] = []
        for _ in 0..<200 where !processor.halted {
            processor.run(cycles: 1)
            if let output = processor.output, output != shown.last ?? 0 { shown.append(output) }
        }
        #expect(shown == [2, 3, 5, 8, 13, 21, 34, 55, 89, 144, 233] && processor.halted && processor.counter == 13)
    }

    @Test func theFlagsAreKeptByCommandsThatDoNotSetThem() throws {
        // 5 is put away: the command that stores it puts nothing in the accumulator, and the nought flag still says "not nought",
        // so the first jump is not taken. 200 + 100 carries; the load after it sets the nought flag anew but leaves the carry,
        // and the jump on carry is taken, to show 7. Either flag lost, and 99 is shown.
        var processor = try EightBit(program: try EightBit.assemble("""
                    ldi 5
                    sta 200
                    jz wrong
                    ldi 200
                    adi 100
                    lda 200
                    jc right
            wrong:  ldi 99
                    out
                    hlt
            right:  ldi 7
                    out
                    hlt
            """))
        processor.run(cycles: 20)
        #expect(processor.output == 7 && processor.halted && processor.accumulator == 7)
    }

    @Test func theClockMustOutlastTheLongestPath() throws {
        // The longest way through the gates: the counter's flip-flop and the program's memory, 2; the decoder's inverter and AND, 4;
        // the OR that tells an operand from an address, 5; the byte's multiplexer, 6; its turning over for a difference, 7; the
        // adder's first gate, 8, and two gates for each of its eight carries but the last, whose sum bit takes one, 23; the AND and
        // the OR that pick the answer, 25; and the gate that sees whether it is nought, 26. The clock is given a tenth more.
        // Clocked four times as fast, the answers of one command are not there when the next clock takes them, and the product
        // is not 42.
        let program = try EightBit.assemble(Self.multiply)
        let processor = try EightBit(program: program)
        #expect(processor.longestPath == 26 && abs(processor.period - 28.6) < 1e-9, "\(processor.longestPath)")
        var slow = try EightBit(program: program, gateDelay: 0.5)
        #expect(slow.longestPath == 13)
        slow.run(cycles: 56)
        #expect(slow.output == 42)
        var hurried = try EightBit(program: program, period: processor.longestPath / 4)
        hurried.run(cycles: 56)
        #expect(hurried.output != 42)
        // The processor is 230 wires driven by gates, flip-flops, memories' bits and the two ties, and its clock and reset: 20 of
        // the decoder, 12 and 8 of the memories, 40 of the adder, 16 of the counter's adding of one, 48 that pick the answer, 26
        // flip-flops, and 60 more gates.
        #expect(processor.netlist.wires.count == 232, "\(processor.netlist.wires.count)")
    }
}
