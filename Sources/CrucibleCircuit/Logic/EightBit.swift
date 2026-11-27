import Foundation

/// A teaching processor of eight bits put together from gates and run in the logic simulator: an accumulator, a program counter,
/// two flags, a memory of 256 bytes, and a program of up to 256 commands of twelve bits, the operation in the high four and its
/// operand in the low eight. Every clock does one command.
///
/// `lda`, `add`, `sub`, `and`, `ora`, `xor` take the byte at the operand's address, `ldi`, `adi`, `sbi` the operand itself; `sta`
/// puts the accumulator at the address; `jmp` goes to the operand, `jz` if the last byte put in the accumulator was nought, `jc`
/// if the last sum carried out of eight bits or the last difference did not borrow; `out` shows the accumulator; `hlt` stops.
public struct EightBit: Sendable {
    public enum Operation: UInt64, CaseIterable, Sendable {
        case nop, lda, ldi, sta, add, adi, sub, sbi, and, ora, xor, jmp, jz, jc, out, hlt
    }

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    public let netlist: LogicNetlist
    /// The longest way through the processor's gates between two clocks, and the clock's period, which must outlast it.
    public let longestPath: Double
    public let period: Double
    public private(set) var simulator: LogicSimulator

    /// Builds the processor round `program`, every gate, flip-flop and memory answering in `gateDelay`, resets it and leaves it
    /// at its first command. The clock's period is the longest path and a tenth more unless told.
    public init(program: [UInt64], gateDelay: Double = 1, period: Double? = nil) throws(Problem) {
        guard program.count <= 256 else { throw Problem("the program has \(program.count) commands: 256 fit") }
        do {
            netlist = try Self.build(program: program, delay: gateDelay)
            longestPath = try netlist.longestPath()
            self.period = period ?? 1.1 * longestPath
            simulator = LogicSimulator(netlist)
            try simulator.set("clock", to: .low)
            try simulator.set("reset", to: .high)
            try simulator.set("reset", to: .low, at: longestPath)
            simulator.run(until: 2 * longestPath)
        } catch { throw Problem(error.description) }
    }

    /// Lets `cycles` clocks pass.
    public mutating func run(cycles: Int) {
        let end = simulator.time + Double(cycles) * period
        // The wires are the processor's own: nothing here can be refused.
        try? simulator.clock("clock", period: period, until: end)
        simulator.run(until: end)
    }

    /// What the processor's registers hold; nil while a bit is not known.
    public var accumulator: UInt64? { try? simulator.number(on: LogicParts.bus("acc.q", 8)) }
    public var counter: UInt64? { try? simulator.number(on: LogicParts.bus("pc.q", 8)) }
    public var output: UInt64? { try? simulator.number(on: LogicParts.bus("out.q", 8)) }
    public var halted: Bool { (try? simulator.value(of: "is.y15")) == .high }

    /// The program's commands from its text: a command to a line, as `loop: add 201 ; the sum`, with a name and a colon before a
    /// command others jump to, and anything after a semicolon left out. Operands are numbers, or names of commands.
    public static func assemble(_ source: String) throws(Problem) -> [UInt64] {
        var lines: [(operation: Operation, operand: String?)] = [], places: [String: Int] = [:]
        for raw in source.split(separator: "\n") {
            var line = raw.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces)
            if let colon = line.firstIndex(of: ":") {
                places[line[..<colon].trimmingCharacters(in: .whitespaces)] = lines.count
                line = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            let words = line.split(whereSeparator: \.isWhitespace)
            guard let word = words.first else { continue }
            guard let operation = Operation.allCases.first(where: { "\($0)" == word.lowercased() }), words.count <= 2 else { throw Problem("no such command: \(line)") }
            lines.append((operation, words.count == 2 ? String(words[1]) : nil))
        }
        var program: [UInt64] = []
        for line in lines {
            var operand: UInt64 = 0
            if let text = line.operand {
                guard let number = places[text] ?? Int(text), 0...255 ~= number else { throw Problem("\(line.operation) \(text): the operand is a number from 0 to 255 or a command's name") }
                operand = UInt64(number)
            }
            program.append(line.operation.rawValue << 8 | operand)
        }
        return program
    }

    private static func build(program: [UInt64], delay: Double) throws(LogicNetlist.Problem) -> LogicNetlist {
        var netlist = LogicNetlist()
        func isOp(_ operation: Operation) -> String { "is.y\(operation.rawValue)" }
        func any(_ name: String, _ inputs: [String]) throws(LogicNetlist.Problem) -> String {
            try netlist.gate(.or, inputs: inputs, output: name, delay: delay)
            return name
        }
        try netlist.constant("low", .low)
        try netlist.constant("high", .high)
        let command = LogicParts.bus("ir", 12), operand = Array(command[0..<8]), accumulator = LogicParts.bus("acc.q", 8), counter = LogicParts.bus("pc.q", 8)
        // The command the counter points at, and which of the sixteen it is.
        try netlist.rom(address: counter, data: command, words: program, delay: delay)
        _ = try LogicParts.decoder(&netlist, "is", inputs: Array(command[8..<12]), delay: delay)
        // The byte the command works on: its operand, or the memory's byte at that address.
        try netlist.ram(address: operand, dataIn: accumulator, dataOut: LogicParts.bus("m", 8), write: isOp(.sta), clock: "clock", delay: delay)
        let immediate = try any("immediate", [isOp(.ldi), isOp(.adi), isOp(.sbi)])
        let byte = try LogicParts.mux(&netlist, "byte", select: immediate, whenLow: LogicParts.bus("m", 8), whenHigh: operand, delay: delay)
        // The sum, or with the byte's bits turned over and a carry in, the difference; and the three bitwise answers.
        let subtract = try any("subtract", [isOp(.sub), isOp(.sbi)])
        let turned = try LogicParts.bitwise(&netlist, "turned", .xor, a: byte, b: [String](repeating: subtract, count: 8), delay: delay)
        let sum = try LogicParts.adder(&netlist, "alu", a: accumulator, b: turned, carryIn: subtract, delay: delay)
        let both = try LogicParts.bitwise(&netlist, "both", .and, a: accumulator, b: byte, delay: delay)
        let either = try LogicParts.bitwise(&netlist, "either", .or, a: accumulator, b: byte, delay: delay)
        let differ = try LogicParts.bitwise(&netlist, "differ", .xor, a: accumulator, b: byte, delay: delay)
        // What goes into the accumulator: the answer of the command's kind.
        let load = try any("load", [isOp(.lda), isOp(.ldi)]), arithmetic = try any("arithmetic", [isOp(.add), isOp(.adi), isOp(.sub), isOp(.sbi)])
        let kinds: [(String, [String])] = [(load, byte), (arithmetic, sum.sum), (isOp(.and), both), (isOp(.ora), either), (isOp(.xor), differ)]
        for bit in 0..<8 {
            for (index, kind) in kinds.enumerated() { try netlist.gate(.and, inputs: [kind.0, kind.1[bit]], output: "pick\(index).y\(bit)", delay: delay) }
            try netlist.gate(.or, inputs: kinds.indices.map { "pick\($0).y\(bit)" }, output: "result\(bit)", delay: delay)
        }
        let result = LogicParts.bus("result", 8), write = try any("write", kinds.map(\.0))
        _ = try LogicParts.register(&netlist, "acc", d: result, clock: "clock", reset: "reset", enable: write, delay: delay)
        try netlist.gate(.nor, inputs: result, output: "nought", delay: delay)
        try netlist.flipFlop(d: "nought", clock: "clock", q: "zero", reset: "reset", enable: write, delay: delay)
        try netlist.flipFlop(d: sum.carryOut, clock: "clock", q: "carry", reset: "reset", enable: arithmetic, delay: delay)
        // Where the counter goes: on by one, or to the operand when the command jumps; it stays on a halt.
        try netlist.gate(.and, inputs: [isOp(.jz), "zero"], output: "jumpZero", delay: delay)
        try netlist.gate(.and, inputs: [isOp(.jc), "carry"], output: "jumpCarry", delay: delay)
        let jump = try any("jump", [isOp(.jmp), "jumpZero", "jumpCarry"])
        let next = try LogicParts.incrementer(&netlist, "inc", a: counter, one: "high", delay: delay)
        let target = try LogicParts.mux(&netlist, "target", select: jump, whenLow: next, whenHigh: operand, delay: delay)
        try netlist.gate(.not, inputs: [isOp(.hlt)], output: "running", delay: delay)
        _ = try LogicParts.register(&netlist, "pc", d: target, clock: "clock", reset: "reset", enable: "running", delay: delay)
        _ = try LogicParts.register(&netlist, "out", d: accumulator, clock: "clock", reset: "reset", enable: isOp(.out), delay: delay)
        return netlist
    }
}
