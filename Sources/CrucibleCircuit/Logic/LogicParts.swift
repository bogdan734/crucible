import Foundation

/// The parts a processor is put together from, each made of gates and flip-flops in a netlist. A part's wires bear its name, a
/// dot, and a letter with the bit's number; a bus is its wires' names, lowest bit first.
public enum LogicParts {
    public static func bus(_ name: String, _ width: Int) -> [String] { (0..<width).map { "\(name)\($0)" } }

    /// Adds `a`, `b` and the carry in, bit by bit, each bit's carry feeding the next: five gates a bit.
    public static func adder(
        _ netlist: inout LogicNetlist, _ name: String, a: [String], b: [String], carryIn: String, delay: Double = 1
    ) throws(LogicNetlist.Problem) -> (sum: [String], carryOut: String) {
        var carry = carryIn
        for bit in a.indices {
            try netlist.gate(.xor, inputs: [a[bit], b[bit]], output: "\(name).p\(bit)", delay: delay)
            try netlist.gate(.xor, inputs: ["\(name).p\(bit)", carry], output: "\(name).s\(bit)", delay: delay)
            try netlist.gate(.and, inputs: [a[bit], b[bit]], output: "\(name).g\(bit)", delay: delay)
            try netlist.gate(.and, inputs: ["\(name).p\(bit)", carry], output: "\(name).t\(bit)", delay: delay)
            try netlist.gate(.or, inputs: ["\(name).g\(bit)", "\(name).t\(bit)"], output: "\(name).c\(bit + 1)", delay: delay)
            carry = "\(name).c\(bit + 1)"
        }
        return (bus("\(name).s", a.count), carry)
    }

    /// Adds one to `a`: two gates a bit.
    public static func incrementer(_ netlist: inout LogicNetlist, _ name: String, a: [String], one: String, delay: Double = 1) throws(LogicNetlist.Problem) -> [String] {
        var carry = one
        for bit in a.indices {
            try netlist.gate(.xor, inputs: [a[bit], carry], output: "\(name).s\(bit)", delay: delay)
            try netlist.gate(.and, inputs: [a[bit], carry], output: "\(name).c\(bit + 1)", delay: delay)
            carry = "\(name).c\(bit + 1)"
        }
        return bus("\(name).s", a.count)
    }

    /// A flip-flop for each bit of `d`, on one clock.
    public static func register(
        _ netlist: inout LogicNetlist, _ name: String, d: [String], clock: String, reset: String? = nil, enable: String? = nil, delay: Double = 1
    ) throws(LogicNetlist.Problem) -> [String] {
        for bit in d.indices { try netlist.flipFlop(d: d[bit], clock: clock, q: "\(name).q\(bit)", reset: reset, enable: enable, delay: delay) }
        return bus("\(name).q", d.count)
    }

    /// One of two buses: `whenHigh` while `select` is high.
    public static func mux(
        _ netlist: inout LogicNetlist, _ name: String, select: String, whenLow: [String], whenHigh: [String], delay: Double = 1
    ) throws(LogicNetlist.Problem) -> [String] {
        for bit in whenLow.indices { try netlist.gate(.mux, inputs: [select, whenLow[bit], whenHigh[bit]], output: "\(name).y\(bit)", delay: delay) }
        return bus("\(name).y", whenLow.count)
    }

    /// As many outputs as the inputs have numbers, the one of the inputs' number high: an inverter for each input and an AND for
    /// each output.
    public static func decoder(_ netlist: inout LogicNetlist, _ name: String, inputs: [String], delay: Double = 1) throws(LogicNetlist.Problem) -> [String] {
        for bit in inputs.indices { try netlist.gate(.not, inputs: [inputs[bit]], output: "\(name).n\(bit)", delay: delay) }
        for number in 0..<1 << inputs.count {
            let terms = inputs.indices.map { number >> $0 & 1 == 1 ? inputs[$0] : "\(name).n\($0)" }
            try netlist.gate(.and, inputs: terms, output: "\(name).y\(number)", delay: delay)
        }
        return bus("\(name).y", 1 << inputs.count)
    }

    /// A gate of `kind` on each pair of bits of `a` and `b`.
    public static func bitwise(
        _ netlist: inout LogicNetlist, _ name: String, _ kind: LogicNetlist.Gate, a: [String], b: [String], delay: Double = 1
    ) throws(LogicNetlist.Problem) -> [String] {
        for bit in a.indices { try netlist.gate(kind, inputs: [a[bit], b[bit]], output: "\(name).y\(bit)", delay: delay) }
        return bus("\(name).y", a.count)
    }
}
