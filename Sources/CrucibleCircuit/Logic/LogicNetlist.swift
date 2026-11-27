import Foundation

/// What a wire carries: low, high, or not known — a flip-flop that nothing has set yet, and whatever depends on it.
public enum LogicLevel: Sendable, Equatable {
    case low, high, unknown

    /// The other level; of the unknown, the unknown.
    var inverted: LogicLevel { self == .unknown ? .unknown : self == .low ? .high : .low }
}

/// Gates and flip-flops joined by named wires. Each wire is driven by one of them at most; the rest are the circuit's inputs.
public struct LogicNetlist: Sendable {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// `mux` passes its second input while its first, the select, is low and its third while it is high; the others take two inputs
    /// or more, `not` one.
    public enum Gate: String, Sendable {
        case not, and, or, nand, nor, xor, xnor, mux

        /// What the gate puts out for `inputs`. A level that settles the answer does so whatever the others are.
        func output(_ inputs: [LogicLevel]) -> LogicLevel {
            switch self {
            case .not: inputs[0].inverted
            case .and: inputs.contains(.low) ? .low : inputs.contains(.unknown) ? .unknown : .high
            case .or: inputs.contains(.high) ? .high : inputs.contains(.unknown) ? .unknown : .low
            case .nand: Gate.and.output(inputs).inverted
            case .nor: Gate.or.output(inputs).inverted
            case .xor: inputs.contains(.unknown) ? .unknown : inputs.filter { $0 == .high }.count % 2 == 1 ? .high : .low
            case .xnor: Gate.xor.output(inputs).inverted
            case .mux: inputs[0] == .low ? inputs[1] : inputs[0] == .high ? inputs[2] : inputs[1] == inputs[2] ? inputs[1] : .unknown
            }
        }
    }

    /// A flip-flop takes `d` to `q` on the clock's rising edge, if its enable is not low; its reset, while high, holds `q` low.
    enum Element: Sendable {
        case gate(Gate, inputs: [Int])
        case flipFlop(d: Int, clock: Int, reset: Int?, enable: Int?)
    }

    public private(set) var wires: [String] = []
    /// What drives each wire and how long after its inputs it answers; nil for an input of the circuit.
    private(set) var drivers: [(element: Element, delay: Double)?] = []
    private var indices: [String: Int] = [:]

    public init() {}

    public mutating func gate(_ kind: Gate, inputs: [String], output: String, delay: Double = 1) throws(Problem) {
        switch kind {
        case .not: guard inputs.count == 1 else { throw Problem("a not gate takes 1 input, not \(inputs.count)") }
        case .mux: guard inputs.count == 3 else { throw Problem("a mux gate takes 3 inputs, not \(inputs.count)") }
        default: guard inputs.count >= 2 else { throw Problem("a \(kind.rawValue) gate takes 2 inputs or more, not \(inputs.count)") }
        }
        try drive(output, by: .gate(kind, inputs: inputs.map { wire($0) }), delay: delay)
    }

    public mutating func flipFlop(d: String, clock: String, q: String, reset: String? = nil, enable: String? = nil, delay: Double = 1) throws(Problem) {
        try drive(q, by: .flipFlop(d: wire(d), clock: wire(clock), reset: reset.map { wire($0) }, enable: enable.map { wire($0) }), delay: delay)
    }

    /// The wire's place among the wires; a wire no gate has named is not there.
    func index(of name: String) throws(Problem) -> Int {
        guard let index = indices[name] else { throw Problem("there is no wire \(name)") }
        return index
    }

    private mutating func drive(_ output: String, by element: Element, delay: Double) throws(Problem) {
        guard delay > 0 else { throw Problem("a gate's delay is above 0, not \(delay)") }
        let index = wire(output)
        guard drivers[index] == nil else { throw Problem("the wire \(output) is driven twice") }
        drivers[index] = (element, delay)
    }

    /// The wire's place, made if the name is new.
    private mutating func wire(_ name: String) -> Int {
        if let index = indices[name] { return index }
        wires.append(name)
        drivers.append(nil)
        indices[name] = wires.count - 1
        return wires.count - 1
    }
}
