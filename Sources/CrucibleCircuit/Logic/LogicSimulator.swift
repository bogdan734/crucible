import Foundation

/// Runs a netlist event by event. A wire that changes wakes what it feeds; each gate answers its own delay later, whatever happens
/// meanwhile, so a signal that arrives by two paths of different length shows as a pulse. Every wire starts unknown, and so does
/// every word of a memory that can be written.
public struct LogicSimulator: Sendable {
    private struct Event {
        let time: Double
        let order: Int
        let wire: Int
        let level: LogicLevel
    }

    public private(set) var time = 0.0
    /// When a wire last changed.
    public private(set) var lastChange = 0.0

    private let netlist: LogicNetlist
    /// For each wire, the wires driven by what it feeds.
    private let fanout: [[Int]]
    private var levels: [LogicLevel]
    /// The level each driven wire was last told to take, so that the same answer is not sent twice.
    private var told: [LogicLevel]
    private var history: [[(time: Double, level: LogicLevel)]]
    /// The words of each memory that can be written; nil for one not known. And which of them each clock wire writes.
    private var words: [[UInt64?]]
    private let written: [Int: [Int]]
    /// A heap by time, and for one time by the order the events were made in.
    private var queue: [Event] = []
    private var made = 0

    public init(_ netlist: LogicNetlist) {
        self.netlist = netlist
        var fanout = [[Int]](repeating: [], count: netlist.wires.count)
        for (output, driver) in netlist.drivers.enumerated() {
            switch driver?.element {
            case .gate(_, let inputs): for input in Set(inputs) { fanout[input].append(output) }
            case .flipFlop(_, let clock, let reset, _): for input in Set([clock] + (reset.map { [$0] } ?? [])) { fanout[input].append(output) }
            case .rom(let memory, _): for input in Set(netlist.roms[memory].address) { fanout[input].append(output) }
            case .ram(let memory, _): for input in Set(netlist.rams[memory].address + [netlist.rams[memory].clock]) { fanout[input].append(output) }
            case .constant, nil: break
            }
        }
        self.fanout = fanout
        levels = [LogicLevel](repeating: .unknown, count: netlist.wires.count)
        told = levels
        history = [[(time: Double, level: LogicLevel)]](repeating: [], count: netlist.wires.count)
        words = netlist.rams.map { [UInt64?](repeating: nil, count: 1 << $0.address.count) }
        written = Dictionary(grouping: netlist.rams.indices, by: { netlist.rams[$0].clock })
        for (wire, driver) in netlist.drivers.enumerated() {
            if case .constant(let level) = driver?.element { push(Event(time: 0, order: made, wire: wire, level: level)) }
        }
    }

    /// Puts an input of the circuit at `level`, now or at a time to come.
    public mutating func set(_ wire: String, to level: LogicLevel, at moment: Double? = nil) throws(LogicNetlist.Problem) {
        let index = try netlist.index(of: wire)
        guard netlist.drivers[index] == nil else { throw LogicNetlist.Problem("the wire \(wire) is driven inside the netlist: it cannot be set") }
        guard (moment ?? time) >= time else { throw LogicNetlist.Problem("the time \(moment ?? time) is past: the simulator is at \(time)") }
        push(Event(time: moment ?? time, order: made, wire: index, level: level))
    }

    /// A clock on an input from now until `end`: low for half a period, high for the other half, over and over.
    public mutating func clock(_ wire: String, period: Double, until end: Double) throws(LogicNetlist.Problem) {
        var edge = time + period / 2
        while edge <= end {
            try set(wire, to: .high, at: edge)
            if edge + period / 2 <= end { try set(wire, to: .low, at: edge + period / 2) }
            edge += period
        }
    }

    /// Lets the circuit run to the time `end`.
    public mutating func run(until end: Double) {
        while let next = queue.first, next.time <= end {
            pop()
            time = next.time
            let before = levels[next.wire]
            guard before != next.level else { continue }
            levels[next.wire] = next.level
            lastChange = next.time
            history[next.wire].append((next.time, next.level))
            if before == .low, next.level == .high { for memory in written[next.wire] ?? [] { write(memory) } }
            for output in fanout[next.wire] { answer(output, to: next.wire, from: before) }
        }
        time = end
    }

    public func value(of wire: String) throws(LogicNetlist.Problem) -> LogicLevel { levels[try netlist.index(of: wire)] }

    /// The number the wires of `bus` carry, lowest bit first; nil while any of them is not known.
    public func number(on bus: [String]) throws(LogicNetlist.Problem) -> UInt64? {
        var indices: [Int] = []
        for wire in bus { indices.append(try netlist.index(of: wire)) }
        return number(indices)
    }

    /// Puts the inputs of `bus`, lowest bit first, at the bits of `number`, now or at a time to come.
    public mutating func set(_ bus: [String], to number: UInt64, at moment: Double? = nil) throws(LogicNetlist.Problem) {
        for (bit, wire) in bus.enumerated() { try set(wire, to: number >> UInt64(bit) & 1 == 1 ? .high : .low, at: moment) }
    }

    /// Every change of the wire so far, in order.
    public func changes(of wire: String) throws(LogicNetlist.Problem) -> [(time: Double, level: LogicLevel)] { history[try netlist.index(of: wire)] }

    /// What drives `output` answers the change of the wire `input` from the level `before`.
    private mutating func answer(_ output: Int, to input: Int, from before: LogicLevel) {
        guard let driver = netlist.drivers[output] else { return }
        let level: LogicLevel
        switch driver.element {
        case .gate(let kind, let inputs):
            level = kind.output(inputs.map { levels[$0] })
        case .constant(let held):
            level = held
        case .rom(let memory, let bit):
            let rom = netlist.roms[memory]
            level = number(rom.address).map { Self.bit(bit, of: $0 < rom.words.count ? rom.words[Int($0)] : 0) } ?? .unknown
        case .ram(let memory, let bit):
            level = number(netlist.rams[memory].address).flatMap { words[memory][Int($0)] }.map { Self.bit(bit, of: $0) } ?? .unknown
        case .flipFlop(let d, let clock, let reset, let enable):
            if let reset, levels[reset] == .high {
                level = .low
            } else if input == clock, before == .low, levels[clock] == .high, enable.map({ levels[$0] != .low }) ?? true {
                // An enable that is not known lets the input in only if that changes nothing.
                level = enable.map { levels[$0] == .unknown } == true && levels[d] != told[output] ? .unknown : levels[d]
            } else {
                return
            }
        }
        guard level != told[output] else { return }
        told[output] = level
        push(Event(time: time + driver.delay, order: made, wire: output, level: level))
    }

    /// The memory's clock has risen. With its write line high the word its address picks takes the data, known or not; with the
    /// line not known that word is not known any more; and with the address not known, no word is.
    private mutating func write(_ memory: Int) {
        let ram = netlist.rams[memory]
        guard levels[ram.write] != .low else { return }
        let data = levels[ram.write] == .high ? number(ram.dataIn) : nil
        if let address = number(ram.address) {
            words[memory][Int(address)] = data
        } else {
            words[memory] = [UInt64?](repeating: nil, count: words[memory].count)
        }
    }

    private func number(_ bus: [Int]) -> UInt64? {
        var number: UInt64 = 0
        for (bit, wire) in bus.enumerated() {
            guard levels[wire] != .unknown else { return nil }
            if levels[wire] == .high { number |= 1 << UInt64(bit) }
        }
        return number
    }

    private static func bit(_ bit: Int, of word: UInt64) -> LogicLevel { word >> UInt64(bit) & 1 == 1 ? .high : .low }

    private mutating func push(_ event: Event) {
        made += 1
        queue.append(event)
        var child = queue.count - 1
        while child > 0, Self.earlier(queue[child], queue[(child - 1) / 2]) {
            queue.swapAt(child, (child - 1) / 2)
            child = (child - 1) / 2
        }
    }

    private mutating func pop() {
        queue.swapAt(0, queue.count - 1)
        queue.removeLast()
        var parent = 0
        while true {
            var first = parent
            for child in [2 * parent + 1, 2 * parent + 2] where child < queue.count && Self.earlier(queue[child], queue[first]) { first = child }
            guard first != parent else { return }
            queue.swapAt(parent, first)
            parent = first
        }
    }

    private static func earlier(_ a: Event, _ b: Event) -> Bool { a.time < b.time || (a.time == b.time && a.order < b.order) }
}
