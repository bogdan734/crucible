import Foundation

extension Circuit {
    /// Where each unknown stands: a node's voltage, or the current through a voltage source or a coil.
    private struct Layout {
        var nodes: [String: Int] = [:]
        /// By the part's place in the list.
        var branches: [Int: Int] = [:]

        var count: Int { nodes.count + branches.count }

        func volts(_ node: String, in unknowns: [Double]) -> Double { nodes[node].map { unknowns[$0] } ?? 0 }

        /// The unknown that is the current through the part at `index`, a voltage source or a coil.
        func current(of index: Int) -> Int {
            guard let unknown = branches[index] else { preconditionFailure("part \(index) has no current among the unknowns") }
            return unknown
        }
    }

    /// What capacitors and coils carry over from the moment before, by the part's place in the list: a capacitor's voltage and its
    /// current, a coil's current and its voltage.
    private struct Memory {
        var held: [Double]
        var other: [Double]
    }

    private enum Mode {
        /// At rest: a capacitor passes nothing and a coil drops nothing.
        case steady
        /// A step of `seconds` on from what `memory` holds, by Euler's backward rule or by the trapezoid one.
        case stepping(seconds: Double, memory: Memory, euler: Bool)
    }

    /// Siemens beside every junction and every channel.
    static let leak = 1e-12
    /// Steps a search is given to settle in.
    static let patience = 500

    /// The circuit at rest with its sources as they are at `time`.
    public func operatingPoint(at time: Double = 0) throws(Problem) -> State {
        let layout = try layout()
        let unknowns = try settled(layout, at: time, .steady, from: [Double](repeating: 0, count: layout.count))
        return state(layout, unknowns, currents(layout, unknowns, at: time, .steady), at: time)
    }

    /// The circuit from rest at time nought on, `step` seconds at a time, until `end`.
    public func transient(step: Double, until end: Double) throws(Problem) -> Trace {
        guard step > 0, end >= step else { throw Problem("a run through time needs a step above nought and an end no sooner than one step, not \(step) s and \(end) s") }
        let layout = try layout()
        var unknowns = try settled(layout, at: 0, .steady, from: [Double](repeating: 0, count: layout.count))
        var flowing = currents(layout, unknowns, at: 0, .steady), trace = Trace()
        record(state(layout, unknowns, flowing, at: 0), in: &trace)
        for index in 1...Int((end / step).rounded()) {
            let time = Double(index) * step, mode = Mode.stepping(seconds: step, memory: memory(layout, unknowns, flowing), euler: index == 1)
            unknowns = try settled(layout, at: time, mode, from: unknowns)
            flowing = currents(layout, unknowns, at: time, mode)
            record(state(layout, unknowns, flowing, at: time), in: &trace)
        }
        return trace
    }

    /// A transistor's channel with its nodes at the given volts: amperes from its drain to its source, and the slopes of that by
    /// the drain's voltage, the gate's and the source's. A p-channel transistor is an n-channel one with every voltage turned
    /// over; and the lower end of the channel, whichever it is, does the source's work.
    static func channel(_ model: Mosfet, drain: Double, gate: Double, source: Double) -> (amperes: Double, slopes: [Double]) {
        let sign = model.channel == .n ? 1.0 : -1.0, forward = sign * (drain - source) >= 0, low = forward ? source : drain
        let found = model.current(gate: sign * (gate - low), drain: abs(drain - source), threshold: sign * model.threshold)
        return forward
            ? (sign * found.amperes, [found.byDrain, found.byGate, -found.byGate - found.byDrain])
            : (-sign * found.amperes, [found.byGate + found.byDrain, -found.byGate, -found.byDrain])
    }

    /// The unknowns' places, the parts checked on the way: names told apart, values that make sense, and a ground to measure from.
    private func layout() throws(Problem) -> Layout {
        var layout = Layout(), names: Set<String> = []
        for part in parts {
            guard names.insert(part.name).inserted else { throw Problem("two parts are called \(part.name)") }
            switch part.kind {
            case .resistor(let value), .capacitor(let value), .inductor(let value):
                guard value > 0 else { throw Problem("\(part.name) needs a value above nought, not \(value)") }
            case .diode(let model):
                guard model.saturation > 0, model.emission > 0, model.thermal > 0 else {
                    throw Problem("\(part.name) is no diode: its saturation current, its emission factor and its thermal voltage are all above nought")
                }
            case .mosfet(let model): guard model.gain > 0 else { throw Problem("\(part.name) needs a gain above nought, not \(model.gain)") }
            case .voltage, .current: break
            }
            for node in part.nodes where node != Self.ground && layout.nodes[node] == nil { layout.nodes[node] = layout.nodes.count }
        }
        guard parts.contains(where: { $0.nodes.contains(Self.ground) }) else { throw Problem("no part is joined to the ground, the node 0") }
        for (index, part) in parts.enumerated() {
            switch part.kind {
            case .voltage, .inductor: layout.branches[index] = layout.count
            default: break
            }
        }
        return layout
    }

    /// The unknowns that satisfy the circuit's equations at `time`. The search starts at `start`, straightens the equations there,
    /// solves, and goes again from the answer until a step moves nothing by more than a millionth: the answer after such a step
    /// is right to far less, and what rounding stirs up in a node held only by leaks is smaller than that.
    private func settled(_ layout: Layout, at time: Double, _ mode: Mode, from start: [Double]) throws(Problem) -> [Double] {
        var guess = start
        for _ in 0..<Self.patience {
            let equations = equations(layout, guess, at: time, mode)
            guard let next = LinearSystem.solve(equations.matrix, equations.right) else {
                throw Problem("the circuit has no single answer: a node has no way to the ground for a steady current, or sources contradict each other")
            }
            if (zip(guess, next).map { abs($1 - $0) }.max() ?? 0) <= 1e-6 { return next }
            let part = reach(layout, from: guess, to: next)
            guess = zip(guess, next).map { $0 + part * ($1 - $0) }
        }
        throw Problem("the circuit's voltages did not settle in \(Self.patience) steps of the search")
    }

    /// How much of the way from the guess to the answer of the straightened equations the search goes: all of it, unless that
    /// would open a junction by more than four of its units of voltage at once. Further open than that, a junction's straightened
    /// line is so steep that the rest of the circuit is lost beside it.
    private func reach(_ layout: Layout, from guess: [Double], to next: [Double]) -> Double {
        var part = 1.0
        for element in parts {
            guard case .diode(let model) = element.kind else { continue }
            func across(_ unknowns: [Double]) -> Double { layout.volts(element.nodes[0], in: unknowns) - layout.volts(element.nodes[1], in: unknowns) }
            let opened = across(next) - across(guess)
            if opened > 0 { part = min(part, 4 * model.unit / opened) }
        }
        return part
    }

    /// The equations with the bending parts made straight at `guess`: a row for each unknown, the currents leaving a node on the
    /// left and those driven into it on the right.
    private func equations(_ layout: Layout, _ guess: [Double], at time: Double, _ mode: Mode) -> (matrix: [[Double]], right: [Double]) {
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: layout.count), count: layout.count)
        var right = [Double](repeating: 0, count: layout.count)
        /// So many siemens between two nodes.
        func conduct(_ a: String, _ b: String, _ siemens: Double) {
            for (near, far) in [(a, b), (b, a)] {
                guard let row = layout.nodes[near] else { continue }
                matrix[row][row] += siemens
                if let column = layout.nodes[far] { matrix[row][column] -= siemens }
            }
        }
        /// So many amperes driven from `a` to `b` whatever the voltages.
        func drive(_ a: String, _ b: String, _ amperes: Double) {
            if let row = layout.nodes[a] { right[row] -= amperes }
            if let row = layout.nodes[b] { right[row] += amperes }
        }
        /// A current from `a` to `b` that is itself an unknown, with its equation: the voltage from `a` to `b`, less `ohms` times
        /// the current, is `volts`.
        func branch(_ unknown: Int, _ a: String, _ b: String, ohms: Double, volts: Double) {
            for (node, sign) in [(a, 1.0), (b, -1.0)] {
                guard let row = layout.nodes[node] else { continue }
                matrix[row][unknown] += sign
                matrix[unknown][row] += sign
            }
            matrix[unknown][unknown] -= ohms
            right[unknown] = volts
        }
        /// A current from `a` to `b` that bends with the voltages of `nodes`: what it is at the guess, and its slope by each.
        func bend(_ a: String, _ b: String, _ amperes: Double, _ nodes: [String], _ slopes: [Double]) {
            var steady = amperes
            for (node, slope) in zip(nodes, slopes) {
                steady -= slope * layout.volts(node, in: guess)
                guard let column = layout.nodes[node] else { continue }
                if let row = layout.nodes[a] { matrix[row][column] += slope }
                if let row = layout.nodes[b] { matrix[row][column] -= slope }
            }
            drive(a, b, steady)
        }
        for (index, part) in parts.enumerated() {
            let (a, b) = (part.nodes[0], part.nodes[part.nodes.count - 1])
            switch part.kind {
            case .resistor(let ohms): conduct(a, b, 1 / ohms)
            case .current(let wave): drive(a, b, wave.value(at: time))
            case .voltage(let wave): branch(layout.current(of: index), a, b, ohms: 0, volts: wave.value(at: time))
            case .capacitor(let farads):
                guard case .stepping(let seconds, let memory, let euler) = mode else { continue }
                let siemens = (euler ? 1 : 2) * farads / seconds
                conduct(a, b, siemens)
                drive(a, b, -siemens * memory.held[index] - (euler ? 0 : memory.other[index]))
            case .inductor(let henries):
                guard case .stepping(let seconds, let memory, let euler) = mode else {
                    branch(layout.current(of: index), a, b, ohms: 0, volts: 0)
                    continue
                }
                let ohms = (euler ? 1 : 2) * henries / seconds
                branch(layout.current(of: index), a, b, ohms: ohms, volts: -ohms * memory.held[index] - (euler ? 0 : memory.other[index]))
            case .diode(let model):
                let found = model.current(at: layout.volts(a, in: guess) - layout.volts(b, in: guess))
                bend(a, b, found.amperes, [a, b], [found.slope, -found.slope])
                conduct(a, b, Self.leak)
            case .mosfet(let model):
                let found = Self.channel(model, drain: layout.volts(a, in: guess), gate: layout.volts(part.nodes[1], in: guess), source: layout.volts(b, in: guess))
                bend(a, b, found.amperes, part.nodes, found.slopes)
                conduct(a, b, Self.leak)
            }
        }
        return (matrix, right)
    }

    /// Amperes through each part, from its first node to its last, with the unknowns found.
    private func currents(_ layout: Layout, _ unknowns: [Double], at time: Double, _ mode: Mode) -> [Double] {
        parts.enumerated().map { index, part in
            let across = layout.volts(part.nodes[0], in: unknowns) - layout.volts(part.nodes[part.nodes.count - 1], in: unknowns)
            switch part.kind {
            case .resistor(let ohms): return across / ohms
            case .current(let wave): return wave.value(at: time)
            case .voltage, .inductor: return unknowns[layout.current(of: index)]
            case .capacitor(let farads):
                guard case .stepping(let seconds, let memory, let euler) = mode else { return 0 }
                let siemens = (euler ? 1 : 2) * farads / seconds
                return siemens * (across - memory.held[index]) - (euler ? 0 : memory.other[index])
            case .diode(let model): return model.current(at: across).amperes + Self.leak * across
            case .mosfet(let model):
                let gate = layout.volts(part.nodes[1], in: unknowns)
                return Self.channel(model, drain: layout.volts(part.nodes[0], in: unknowns), gate: gate, source: layout.volts(part.nodes[2], in: unknowns)).amperes + Self.leak * across
            }
        }
    }

    /// What the capacitors and the coils carry over to the next moment.
    private func memory(_ layout: Layout, _ unknowns: [Double], _ flowing: [Double]) -> Memory {
        var memory = Memory(held: [Double](repeating: 0, count: parts.count), other: [Double](repeating: 0, count: parts.count))
        for (index, part) in parts.enumerated() {
            let across = layout.volts(part.nodes[0], in: unknowns) - layout.volts(part.nodes[1], in: unknowns)
            switch part.kind {
            case .capacitor: (memory.held[index], memory.other[index]) = (across, flowing[index])
            case .inductor: (memory.held[index], memory.other[index]) = (flowing[index], across)
            default: break
            }
        }
        return memory
    }

    private func state(_ layout: Layout, _ unknowns: [Double], _ flowing: [Double], at time: Double) -> State {
        var voltages = layout.nodes.mapValues { unknowns[$0] }
        voltages[Self.ground] = 0
        return State(time: time, voltages: voltages, currents: Dictionary(uniqueKeysWithValues: zip(parts.map(\.name), flowing)))
    }

    private func record(_ state: State, in trace: inout Trace) {
        trace.times.append(state.time)
        for (node, volts) in state.voltages { trace.voltages[node, default: []].append(volts) }
        for (name, amperes) in state.currents { trace.currents[name, default: []].append(amperes) }
    }
}
