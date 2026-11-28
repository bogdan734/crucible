import CrucibleCircuit
import CrucibleCore
import CrucibleFlow
import Foundation

/// The tools of electronics: a circuit solved, a program run on a processor, and a chip's heat followed out to the air.
extension ToolBox {
    static var circuitTools: [Tool] { [circuitSolveTool, riscvRunTool, chipHeatTool] }

    /// Steps a circuit or a chip's heat is followed in through time.
    static let stepsThroughTime = 2000

    static let circuitSolveTool = Tool(
        spec: ToolSpec(
            name: "circuit_solve",
            description: """
                Solve an electric circuit: its voltages and currents at rest, or through time from the moment its switched sources \
                come on. The circuit is the netlist given here, or that of a component of kind circuit (circuit: its id; the first \
                circuit when left out). A netlist is parts parted by ";" or line ends, each a name whose first letter says what it \
                is, then its nodes and its numbers: R1 in out 4.7k (ohms); C1 out 0 100n (farads); L1 a b 2m (henries); V1 in 0 5, \
                a voltage source, plus then minus: steady, "step 5" (on from time nought) or "sine 10 50" (volts, hertz); I1 0 out \
                2m, a current source driving from its first node to its second; D1 a k (anode, cathode; is=1e-14 n=1); M1 d g s \
                nmos vt=1 k=200u lambda=0.02 (drain, gate, source; nmos or pmos, whose vt is negative; k in A/V2). Node 0 is the \
                ground. Numbers take the letters f p n u m k meg g t. seconds: how long to follow the circuit (the component's \
                duration when left out; nought or nothing: at rest only). watch: names of nodes and parts to tell of, parted by \
                spaces (all of them when left out). The answer at rest, the switched sources on and the sines at nought: volts at \
                each node and amperes through each part, from its first node to its second (through a source from plus to \
                minus, so a source that feeds has a negative current). Through time, for each name: its value at the start and at the end, its least and its most with their \
                times, and eleven values evenly spaced, whose times are lineAtS.
                """,
            parameters: schema(
                [
                    "circuit": "id of a circuit component; the first circuit when left out", "netlist": "the circuit's parts, instead of a component's",
                    "watch": "names of nodes and parts, parted by spaces; all when left out",
                ], required: [],
                extra: ["seconds": ["type": "number", "description": "how long to follow the circuit; at rest when nought or left out"]]))
    ) { box, arguments, _ in
        try box.circuitSolve(arguments)
    }

    static let riscvRunTool = Tool(
        spec: ToolSpec(
            name: "riscv_run",
            description: """
                Run a program of RISC-V's base instructions (RV32I: no multiply or divide) and tell what it left and what it cost. \
                The program is the source given here, or that of a component of kind program (program: its id; the first program \
                when left out). Source: instructions parted by ";" or line ends, operands after commas, a name ending in a colon \
                where a jump may land, "#" before a comment; registers by number (x5) or name (t0, a0, sp); 8(sp) for an address; \
                .word for data; the shorthands nop, li, la, mv, not, neg, j, jr, ret, call, beqz, bnez, bgt, ble, bgtu, bleu. The \
                program must stop at ebreak (or ecall). The answer: why it stopped, the instructions done, the registers that are \
                not nought (signed), and what a pipeline of five stages took: cycles, cycles an instruction, cycles waited behind \
                loads, wrong guesses of the fetch (two cycles each). predictor: not_taken (the default) or two_bit. dataCache, \
                instructionCache: "blockBytes sets ways", such as "16 16 1"; a miss costs missPenalty cycles (10). words: \
                "address count", to read that many words of the memory after the run.
                """,
            parameters: schema(
                [
                    "program": "id of a program component; the first program when left out", "source": "the program's text, instead of a component's",
                    "predictor": "not_taken or two_bit", "dataCache": "\"blockBytes sets ways\"; no cache when left out",
                    "instructionCache": "\"blockBytes sets ways\"; no cache when left out", "words": "\"address count\": words of memory to read after the run",
                ], required: [],
                extra: ["missPenalty": ["type": "integer", "description": "cycles a cache miss costs; 10 when left out"]]))
    ) { box, arguments, _ in
        try box.riscvRun(arguments)
    }

    static let chipHeatTool = Tool(
        spec: ToolSpec(
            name: "chip_heat",
            description: """
                How warm a chip gets: its blocks' watts on their way out through the die, the case and the heat sink to the air. \
                blocks: a list of {name, watts, kelvinsPerWatt from the block to the first stage, joulesPerKelvin}; stages: a list \
                of {name, kelvinsPerWatt to the next stage, the last one's to the air, joulesPerKelvin}, such as die, case, sink; \
                airC: the air's temperature, 25 when left out. The answer: where each part settles, in °C, and the hottest. \
                seconds: follow the warming for that long from the moment the blocks are switched on, all having been as warm as \
                the air; then joulesPerKelvin is needed for every part, and the answer adds each part's °C at the end and the \
                seconds it took to go nine tenths of its way. A heat sink's kelvinsPerWatt can be had from a run of the tunnel \
                with a heated body: the body's temperature above the air's, over the watts it gives off.
                """,
            parameters: schema(
                [:], required: ["blocks"],
                extra: [
                    "blocks": [
                        "type": "array", "description": "the chip's blocks",
                        "items": [
                            "type": "object",
                            "properties": [
                                "name": ["type": "string"], "watts": ["type": "number"], "kelvinsPerWatt": ["type": "number"], "joulesPerKelvin": ["type": "number"],
                            ],
                            "required": ["name", "watts", "kelvinsPerWatt"],
                        ],
                    ],
                    "stages": [
                        "type": "array", "description": "what the heat passes on its way to the air, in order",
                        "items": [
                            "type": "object", "properties": ["name": ["type": "string"], "kelvinsPerWatt": ["type": "number"], "joulesPerKelvin": ["type": "number"]],
                            "required": ["name", "kelvinsPerWatt"],
                        ],
                    ],
                    "airC": ["type": "number", "description": "the air's temperature, °C; 25 when left out"],
                    "seconds": ["type": "number", "description": "how long to follow the warming; settled only when left out"],
                ]))
    ) { _, arguments, _ in
        try chipHeat(arguments)
    }

    func circuitSolve(_ arguments: JSONValue) throws -> JSONValue {
        // Less than a thousandth of a leak's picoampere is the dust of the sums, and is told as nought.
        func rounded(_ value: Double) -> JSONValue { .number(abs(value) < 1e-15 ? 0 : Digits.significant(value)) }
        var seconds = arguments["seconds"]?.number
        let netlist: String
        if let given = arguments["netlist"]?.string {
            netlist = given
        } else {
            let kept = try kept(arguments, "circuit", CircuitKinds.circuit, key: "netlist")
            netlist = kept.words
            if seconds == nil, case .number(let duration) = store.graph.value(of: kept.component.id, key: "duration", registry: store.registry) { seconds = duration }
        }
        let asked = (arguments["watch"]?.string ?? "").split { $0 == " " || $0 == "," }.map { String($0) }
        /// The names to tell of, with what is known of each: all of them, or the ones asked for, each of which must be there.
        func watched<Value>(_ volts: [String: Value], _ amperes: [String: Value]) throws -> (volts: [String: Value], amperes: [String: Value]) {
            let nodes = volts.filter { $0.key != Circuit.ground }
            guard !asked.isEmpty else { return (nodes, amperes) }
            if let stranger = asked.first(where: { nodes[$0] == nil && amperes[$0] == nil }) {
                throw Failure("nothing in the circuit is called \(stranger): its nodes are \(nodes.keys.sorted().joined(separator: ", ")), its parts \(amperes.keys.sorted().joined(separator: ", "))")
            }
            return (nodes.filter { asked.contains($0.key) }, amperes.filter { asked.contains($0.key) })
        }
        let trust =
            "The modified nodal method; diodes by Shockley's equation and transistors by the square law, with no capacitances of their own, "
            + "so a switch is instant. Checked: a divider and a bridge to the last digit; RC, RL and RLC within 0.005 % of their formulas."
        do {
            let circuit = try CircuitNetlist.circuit(netlist)
            guard let seconds, seconds > 0 else {
                // An instant after time nought: the switched sources are on, and a sine has not yet left nought.
                let state = try circuit.operatingPoint(at: .leastNormalMagnitude), told = try watched(state.voltages, state.currents)
                return ["volts": .object(told.volts.mapValues(rounded)), "amperes": .object(told.amperes.mapValues(rounded)), "trust": .string(trust)]
            }
            let trace = try circuit.transient(step: seconds / Double(Self.stepsThroughTime), until: seconds), told = try watched(trace.voltages, trace.currents)
            let marks = stride(from: 0, through: Self.stepsThroughTime, by: Self.stepsThroughTime / 10)
            func line(_ values: [Double]) -> JSONValue {
                let least = values.indices.min { values[$0] < values[$1] } ?? 0, most = values.indices.max { values[$0] < values[$1] } ?? 0
                return [
                    "start": rounded(values[0]), "end": rounded(values[values.count - 1]),
                    "least": ["value": rounded(values[least]), "atS": rounded(trace.times[least])],
                    "most": ["value": rounded(values[most]), "atS": rounded(trace.times[most])], "line": .array(marks.map { rounded(values[$0]) }),
                ]
            }
            return [
                "seconds": rounded(seconds), "lineAtS": .array(marks.map { rounded(trace.times[$0]) }), "volts": .object(told.volts.mapValues(line)),
                "amperes": .object(told.amperes.mapValues(line)),
                "trust": .string(trust + " Through time: \(Self.stepsThroughTime) steps of the trapezoid rule, from the circuit at rest at time nought."),
            ]
        } catch let problem as Circuit.Problem {
            throw Failure(problem.description)
        }
    }

    func riscvRun(_ arguments: JSONValue) throws -> JSONValue {
        let source = try arguments["source"]?.string ?? kept(arguments, "program", CircuitKinds.program, key: "source").words
        /// A list of whole numbers written with spaces, as many as `names`, none below `least`.
        func numbers(_ key: String, _ names: String, count: Int, least: Int) throws -> [Int]? {
            guard let written = arguments[key]?.string else { return nil }
            let found = written.split(separator: " ").compactMap { Int($0) }
            guard found.count == count, written.split(separator: " ").count == count, found.allSatisfy({ $0 >= least }) else {
                throw Failure("\(key) is \"\(names)\", whole numbers of \(least) or more")
            }
            return found
        }
        var setup = RVPipeline.Setup()
        switch arguments["predictor"]?.string {
        case nil, "not_taken": break
        case "two_bit": setup.predictor = .twoBit
        default: throw Failure("predictor is not_taken or two_bit")
        }
        setup.dataCache = try numbers("dataCache", "blockBytes sets ways", count: 3, least: 1).map { .init(blockBytes: $0[0], sets: $0[1], ways: $0[2]) }
        setup.instructionCache = try numbers("instructionCache", "blockBytes sets ways", count: 3, least: 1).map { .init(blockBytes: $0[0], sets: $0[1], ways: $0[2]) }
        if let penalty = arguments["missPenalty"]?.number {
            guard penalty >= 0, penalty <= 1000 else { throw Failure("missPenalty lies between 0 and 1000 cycles") }
            setup.missPenalty = Int(penalty)
        }
        let peek = try numbers("words", "address count", count: 2, least: 0)
        if let peek, peek[1] > 64 || peek[0] > setup.memory { throw Failure("words reads 64 words at most, from an address the memory of \(setup.memory) bytes has") }
        func signed(_ value: UInt32) -> JSONValue { .number(Double(Int32(bitPattern: value))) }
        do {
            let words = try RVAssembler.assemble(source)
            var reference = RV32I(memory: setup.memory), pipeline = RVPipeline(setup)
            try reference.load(words)
            try pipeline.load(words)
            let limit = 1_000_000, stop = try reference.run(limit: limit)
            guard stop != .limit else { throw RVInstruction.Problem("the program did not stop within \(limit) instructions: it must come to ebreak") }
            _ = try pipeline.run(limit: 100 + reference.executed * (4 + 2 * setup.missPenalty))
            var cost: [String: JSONValue] = [
                "cycles": .number(Double(pipeline.counts.cycles)), "cyclesPerInstruction": .number(Digits.significant(pipeline.counts.cyclesPerInstruction)),
                "loadStalls": .number(Double(pipeline.counts.loadStalls)), "wrongGuesses": .number(Double(pipeline.counts.flushes)),
            ]
            for (name, cache) in [("dataCache", pipeline.dataCache), ("instructionCache", pipeline.instructionCache)] {
                if let cache { cost[name] = ["hits": .number(Double(cache.hits)), "misses": .number(Double(cache.misses))] }
            }
            var answer: [String: JSONValue] = [
                "stop": stop == .call ? "call" : "breakpoint", "instructions": .number(Double(reference.executed)), "counter": .number(Double(reference.counter)),
                "registers": .object(Dictionary(uniqueKeysWithValues: zip(RVAssembler.names, reference.registers).filter { $0.1 != 0 }.map { ($0.0, signed($0.1)) })),
                "pipeline": .object(cost),
                "trust": .string(
                    "RV32I's forty instructions on a machine that does one at a time, and on a pipeline of five stages that must leave the same "
                        + "registers and memory: answers passed from the two stages ahead, a cycle's wait behind a load, branches settled in the third stage."),
            ]
            if let peek { answer["words"] = .array(try (0..<peek[1]).map { signed(try reference.memory.read(bytes: 4, at: UInt32(peek[0] + 4 * $0))) }) }
            return .object(answer)
        } catch let problem as RVInstruction.Problem {
            throw Failure(problem.description)
        }
    }

    static func chipHeat(_ arguments: JSONValue) throws -> JSONValue {
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        let seconds = arguments["seconds"]?.number
        /// The parts listed under `key`: each one's name, the numbers asked of it by `fields`, and its heat capacity.
        func parts(_ key: String, _ fields: [String]) throws -> [(name: String, numbers: [Double], capacity: Double)] {
            guard case .array(let items) = arguments[key] ?? .array([]) else { throw Failure("\(key) is a list of parts") }
            return try items.map { item in
                guard let name = item["name"]?.string, !name.isEmpty else { throw Failure("every one of \(key) needs a name") }
                func number(_ field: String) throws -> Double {
                    guard let value = item[field]?.number else { throw Failure("\(name) needs \(field)") }
                    return value
                }
                // At rest a part's heat capacity changes nothing: one that is not given is taken for a joule a kelvin.
                let capacity = try seconds == nil ? (item["joulesPerKelvin"]?.number ?? 1) : number("joulesPerKelvin")
                return (name, try fields.map(number), capacity)
            }
        }
        let air = (arguments["airC"]?.number ?? 25) + 273.15
        let blocks = try parts("blocks", ["watts", "kelvinsPerWatt"]).map { ChipHeat.Block(name: $0.name, watts: $0.numbers[0], resistance: $0.numbers[1], capacity: $0.capacity) }
        let stages = try parts("stages", ["kelvinsPerWatt"]).map { ChipHeat.Stage(name: $0.name, resistance: $0.numbers[0], capacity: $0.capacity) }
        guard !blocks.isEmpty else { throw Failure("blocks lists the chip's blocks, one at least: {name, watts, kelvinsPerWatt}") }
        if let seconds, seconds <= 0 { throw Failure("seconds is how long to follow the warming: above nought") }
        let chip = ChipHeat(blocks: blocks, stages: stages, ambient: air), settled: [String: Double]
        do { settled = try chip.steady() } catch { throw Failure(error.description) }
        var answer: [String: JSONValue] = [
            "settledC": .object(settled.mapValues { rounded($0 - 273.15) }),
            "hottest": .string(settled.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key ?? ""),
            "trust": .string(
                "Heat as a circuit: each part one temperature, the ways out and the heat capacities as given, nothing radiated. "
                    + "Checked: settled temperatures are watts times kelvins a watt exactly; warming follows its exponents within 0.01 K."),
        ]
        guard let seconds else { return .object(answer) }
        let warming: (times: [Double], kelvins: [String: [Double]])
        do { warming = try chip.warming(step: seconds / Double(stepsThroughTime), until: seconds) } catch { throw Failure(error.description) }
        var told: [String: JSONValue] = [:]
        for (name, line) in warming.kelvins {
            let rise = (settled[name] ?? air) - air
            var part: [String: JSONValue] = ["endC": rounded(line[line.count - 1] - 273.15)]
            if rise > 0, let reached = line.firstIndex(where: { $0 - air >= 0.9 * rise }) { part["secondsToNineTenths"] = rounded(warming.times[reached]) }
            told[name] = .object(part)
        }
        answer["warming"] = .object(told)
        return .object(answer)
    }

    /// The component the argument `name` names, or the first of its kind when the argument is left out, and the words it keeps
    /// under `key`, which no other kind has.
    private func kept(_ arguments: JSONValue, _ name: String, _ spec: ComponentSpec, key: ParamKey) throws -> (component: Component, words: String) {
        let component: Component
        if arguments[name]?.string != nil {
            component = try self.component(arguments, name)
        } else if let first = store.graph.components.values.filter({ $0.kind == spec.kind }).min(by: { $0.id.raw < $1.id.raw }) {
            component = first
        } else {
            throw Failure("there is no \(name): write it out here, or add one with add_component kind \(spec.kind)")
        }
        guard case .text(let words) = store.graph.value(of: component.id, key: key, registry: store.registry) else {
            throw Failure("\(component.id.raw) is no \(name)")
        }
        return (component, words)
    }
}
