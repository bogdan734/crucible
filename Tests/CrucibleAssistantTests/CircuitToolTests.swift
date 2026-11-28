import CrucibleCircuit
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

/// `circuit_solve`, `riscv_run` and `chip_heat`: a circuit, a program and a chip's heat asked about in the chat.
@MainActor @Suite struct CircuitToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let tools: ToolBox

    private static let sum = "li t0, 100; li a0, 0; loop: add a0, a0, t0; addi t0, t0, -1; bnez t0, loop; ebreak"
    private static let walk = "li s0, 0x400; li t2, 2; pass: mv t0, s0; li t1, 64; loop: lw t3, 0(t0); addi t0, t0, 4; addi t1, t1, -1; bnez t1, loop; addi t2, t2, -1; bnez t2, pass; ebreak"

    init() {
        tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func aCircuitAtRestIsToldInVoltsAndAmperes() async {
        // 10 V over 1 kΩ and 3 kΩ: 7.5 V at the middle, 2.5 mA down the resistors and out of the source's plus.
        let divider: JSONValue = "V1 top 0 10; R1 top mid 1k; R2 mid 0 3k"
        let found = await call("circuit_solve", ["netlist": divider])
        #expect(found["volts"] == ["top": 10, "mid": 7.5] && found["amperes"] == ["V1": -0.0025, "R1": 0.0025, "R2": 0.0025], "\(found)")
        #expect(found["trust"]?.string?.hasPrefix("The modified nodal method") == true && found["seconds"] == nil)
        // Only what is watched, by spaces or commas; a name that is not there is said with the names that are.
        let watched = await call("circuit_solve", ["netlist": divider, "watch": "mid, R1"])
        #expect(watched["volts"] == ["mid": 7.5] && watched["amperes"] == ["R1": 0.0025])
        #expect(await call("circuit_solve", ["netlist": divider, "watch": "mid nowhere"])["error"]?.string == "nothing in the circuit is called nowhere: its nodes are mid, top, its parts R1, R2, V1")
        // At rest a switched source is on and a sine at nought: the capacitor is full, and the sine's node at 0 V.
        let settled = await call("circuit_solve", ["netlist": "V1 in 0 step 5; R1 in out 1k; C1 out 0 1u; V2 s 0 sine 3 50; R2 s 0 100", "seconds": 0])
        #expect(settled["volts"] == ["in": 5, "out": 5, "s": 0], "\(settled)")
    }

    @Test func aCircuitThroughTimeIsToldByItsEndsItsExtremesAndElevenPoints() async {
        // 5 V switched on to 1 kΩ and 1 µF, followed for five of its milliseconds: the capacitor ends at 5 (1 − e^(−5)) = 4.966 V,
        // is half way there after 2.5 ms at 4.59 V, and its current starts at 5 mA less what the first step takes and ends at
        // 5 mA e^(−5) = 33.69 µA.
        let found = await call("circuit_solve", ["netlist": "V1 in 0 step 5; R1 in out 1k; C1 out 0 1u", "seconds": 0.005])
        let out = found["volts"]?["out"], current = found["amperes"]?["C1"]
        #expect(number(out?["start"]) == 0 && number(out?["end"]) == 4.966 && out?["least"] == ["value": 0, "atS": 0] && out?["most"] == ["value": 4.966, "atS": 0.005], "\(String(describing: out))")
        guard case .array(let line)? = out?["line"], case .array(let times)? = found["lineAtS"] else {
            Issue.record("no line: \(found)")
            return
        }
        #expect(line.count == 11 && number(line[5]) == 4.59 && number(line[10]) == 4.966 && times == [0, 0.0005, 0.001, 0.0015, 0.002, 0.0025, 0.003, 0.0035, 0.004, 0.0045, 0.005])
        #expect(number(current?["start"]) == 0 && number(current?["end"]) == 3.369e-5 && current?["most"] == ["value": 0.004988, "atS": 2.5e-6], "\(String(describing: current))")
        #expect(number(found["seconds"]) == 0.005 && found["trust"]?.string?.hasSuffix("2000 steps of the trapezoid rule, from the circuit at rest at time nought.") == true)
        // The source's node is at its 5 V from the first step on, and least at the start.
        #expect(found["volts"]?["in"]?["least"] == ["value": 0, "atS": 0] && number(found["volts"]?["in"]?["end"]) == 5 && found["volts"]?["0"] == nil)
        // Watched through time.
        let watched = await call("circuit_solve", ["netlist": "V1 in 0 step 5; R1 in out 1k; C1 out 0 1u", "seconds": 0.005, "watch": "R1"])
        #expect(watched["volts"] == [:] && number(watched["amperes"]?["R1"]?["end"]) == 3.369e-5)
    }

    @Test func aKeptCircuitIsSolvedByItsId() async throws {
        #expect(await call("circuit_solve", [:])["error"]?.string == "there is no circuit: write it out here, or add one with add_component kind circuit")
        _ = await call("add_component", ["kind": "circuit", "name": "Фильтр"])
        _ = await call("add_component", ["kind": "tank", "name": "Бак"])
        _ = await call("add_component", ["kind": "box", "name": "Брусок"])
        let circuit = try #require(store.graph.components.values.first { $0.kind == "circuit" }), tank = try #require(store.graph.components.values.first { $0.kind == "tank" })
        // A box whose id comes before the circuit's is not taken for the first circuit.
        #expect(try #require(store.graph.components.values.first { $0.kind == "box" }).id.raw < circuit.id.raw)
        // As it comes: 5 V switched on to 1 kΩ and 1 µF, followed for its 5 ms; the first circuit, by its id, when none is named.
        _ = await call("add_component", ["kind": "circuit", "name": "Делитель", "values": ["netlist": "V1 a 0 8; R1 a b 1k; R2 b 0 1k", "duration": "0 ms"]])
        let other = try #require(store.graph.components.values.first { $0.kind == "circuit" && $0.id != circuit.id })
        let second = await call("circuit_solve", ["circuit": .string(other.id.raw)])
        #expect(circuit.id.raw < other.id.raw && second["volts"] == ["a": 8, "b": 4], "\(second)")
        let first = await call("circuit_solve", [:]), named = await call("circuit_solve", ["circuit": .string(circuit.id.raw)])
        #expect(number(first["volts"]?["out"]?["end"]) == 4.966 && number(first["seconds"]) == 0.005 && named == first, "\(first)")
        // For another time than its own; at rest; and with a netlist of the call's own instead.
        #expect(number(await call("circuit_solve", ["seconds": 0.001])["volts"]?["out"]?["end"]) == 3.161)
        #expect(await call("circuit_solve", ["seconds": 0])["volts"] == ["in": 5, "out": 5])
        #expect(await call("circuit_solve", ["netlist": "V1 a 0 2; R1 a 0 4", "seconds": 0])["amperes"] == ["V1": -0.5, "R1": 0.5])
        // The circuit's words changed, and what is no circuit.
        _ = await call("set_parameter", ["component": .string(circuit.id.raw), "key": "netlist", "value": "V1 a 0 9; R1 a b 2k; R2 b 0 1k"])
        _ = await call("set_parameter", ["component": .string(circuit.id.raw), "key": "duration", "value": "0 ms"])
        #expect(await call("circuit_solve", [:])["volts"] == ["a": 9, "b": 3])
        #expect(await call("circuit_solve", ["circuit": .string(tank.id.raw)])["error"]?.string == "\(tank.id.raw) is no circuit")
        #expect(await call("circuit_solve", ["circuit": "nothing"])["error"]?.string?.hasPrefix("no component nothing; there are: ") == true)
    }

    @Test func aCircuitThatCannotBeSolvedIsToldWhy() async {
        #expect(await call("circuit_solve", ["netlist": "Q1 a b c"])["error"]?.string == "line 1 is no part of a circuit: Q1 a b c")
        #expect(await call("circuit_solve", ["netlist": "V1 a 0 5; R1 b c 1k"])["error"]?.string?.hasPrefix("the circuit has no single answer") == true)
        #expect(await call("circuit_solve", ["netlist": "V1 a 0 5; R1 a 0 1k", "seconds": 1e-3, "watch": "b"])["error"]?.string?.hasPrefix("nothing in the circuit is called b") == true)
        #expect(await call("circuit_solve", ["netlist": "V1 a b 5; R1 a b 1k", "seconds": 1e-3])["error"]?.string == "no part is joined to the ground, the node 0")
    }

    @Test func aProgramIsRunAndItsCostTold() async {
        // The sum of 1 to 100: 5050 in a0, 302 instructions, and on the pipeline 505 cycles, 99 wrong guesses at two cycles each.
        let found = await call("riscv_run", ["source": .string(Self.sum)])
        #expect(found["stop"] == "breakpoint" && found["instructions"] == 302 && found["counter"] == 20 && found["registers"] == ["a0": 5050], "\(found)")
        #expect(found["pipeline"] == ["cycles": 505, "cyclesPerInstruction": 1.672, "loadStalls": 0, "wrongGuesses": 99], "\(found)")
        #expect(found["trust"]?.string?.hasPrefix("RV32I's forty instructions") == true && found["words"] == nil)
        // With a memory of what the branch did: 311 cycles and two wrong guesses.
        let guessing = await call("riscv_run", ["source": .string(Self.sum), "predictor": "two_bit"])
        #expect(guessing["pipeline"] == ["cycles": 311, "cyclesPerInstruction": 1.03, "loadStalls": 0, "wrongGuesses": 2] && guessing["registers"] == ["a0": 5050])
        #expect(await call("riscv_run", ["source": .string(Self.sum), "predictor": "not_taken"])["pipeline"] == found["pipeline"])
        // 64 words walked twice through caches of 16 blocks of 16 bytes: 16 misses for the data, 3 for the instructions, and
        // seven cycles for each on top of the 781.
        let cached = await call("riscv_run", ["source": .string(Self.walk), "dataCache": "16 16 1", "instructionCache": "16 16 1", "missPenalty": 7])
        #expect(cached["pipeline"]?["dataCache"] == ["hits": 112, "misses": 16] && cached["pipeline"]?["instructionCache"]?["misses"] == 3, "\(cached)")
        #expect(cached["pipeline"]?["cycles"] == 914 && number(cached["instructions"]) == 522)
        #expect(await call("riscv_run", ["source": .string(Self.walk), "dataCache": "16 16 1"])["pipeline"]?["cycles"] == 941)
        // Two arrays 256 bytes apart read turn by turn: 16 sets of one block of 16 bytes put each other out at every read; blocks
        // of 32 bytes in 16 sets keep them apart, 8 blocks each; and 8 sets of two blocks of 16 hold both, a miss a block.
        let turns = "li s0, 0x400; li t1, 64; loop: lw t3, 0(s0); lw t4, 256(s0); addi s0, s0, 4; addi t1, t1, -1; bnez t1, loop; ebreak"
        for (cache, misses) in [("16 16 1", 128), ("32 16 1", 16), ("16 8 2", 32)] {
            #expect(await call("riscv_run", ["source": .string(turns), "dataCache": .string(cache)])["pipeline"]?["dataCache"]?["misses"] == .number(Double(misses)), "\(cache)")
        }
        let fetched = await call("riscv_run", ["source": .string(turns), "instructionCache": "8 4 1"])
        #expect(fetched["pipeline"]?["instructionCache"]?["misses"] == 5 && fetched["pipeline"]?["dataCache"] == nil, "\(fetched)")
        // Registers are told with their signs, the ones at nought left out; an environment call stops as a breakpoint does.
        let signed = await call("riscv_run", ["source": "li a0, -5; li t0, 0x80000000; li s1, 7; ecall"])
        #expect(signed["registers"] == ["a0": -5, "t0": -2_147_483_648, "s1": 7] && signed["stop"] == "call" && signed["counter"] == 16)
        // Words of the memory after the run.
        let stored = await call("riscv_run", ["source": "li t0, -7; sw t0, 256(x0); li t1, 9; sw t1, 260(x0); ebreak", "words": "256 3"])
        #expect(stored["words"] == [-7, 9, 0])
    }

    @Test func aKeptProgramIsRunByItsId() async throws {
        #expect(await call("riscv_run", [:])["error"]?.string == "there is no program: write it out here, or add one with add_component kind program")
        _ = await call("add_component", ["kind": "program", "name": "Сумма"])
        let program = try #require(store.graph.components.values.first { $0.kind == "program" })
        // As it comes, the sum of 1 to 100.
        #expect(await call("riscv_run", [:])["registers"] == ["a0": 5050])
        #expect(await call("riscv_run", ["program": .string(program.id.raw), "predictor": "two_bit"])["pipeline"]?["cycles"] == 311)
        _ = await call("set_parameter", ["component": .string(program.id.raw), "key": "source", "value": "li a0, 3; slli a0, a0, 4; ebreak"])
        #expect(await call("riscv_run", [:])["registers"] == ["a0": 48])
        #expect(await call("riscv_run", ["source": "li a1, 1; ebreak"])["registers"] == ["a1": 1])
    }

    @Test func aProgramThatCannotBeRunIsToldWhy() async {
        #expect(await call("riscv_run", ["source": "frobnicate a0"])["error"]?.string == "this is no line of RV32I: frobnicate a0")
        #expect(await call("riscv_run", ["source": "here: j here"])["error"]?.string == "the program did not stop within 1000000 instructions: it must come to ebreak")
        #expect(await call("riscv_run", ["source": "lw a0, -4(x0); ebreak"])["error"]?.string == "the memory has no address 0xFFFFFFFC")
        #expect(await call("riscv_run", ["source": .string(Self.sum), "predictor": "oracle"])["error"]?.string == "predictor is not_taken or two_bit")
        for bad in ["16 16", "16 0 1", "16 16 one", "16 16 1 1", "16 16 1 x", "-16 16 1", "16 16 0"] {
            #expect(await call("riscv_run", ["source": .string(Self.sum), "dataCache": .string(bad)])["error"]?.string == "dataCache is \"blockBytes sets ways\", whole numbers of 1 or more", "\(bad)")
        }
        #expect(await call("riscv_run", ["source": .string(Self.sum), "instructionCache": "0 1 1"])["error"]?.string == "instructionCache is \"blockBytes sets ways\", whole numbers of 1 or more")
        for bad in [-1, 1001] {
            #expect(await call("riscv_run", ["source": .string(Self.sum), "missPenalty": .number(Double(bad))])["error"]?.string == "missPenalty lies between 0 and 1000 cycles")
        }
        #expect(await call("riscv_run", ["source": .string(Self.walk), "dataCache": "16 16 1", "missPenalty": 0])["pipeline"]?["cycles"] == 781)
        for bad in ["0 65", "65537 1", "0", "0 -1"] {
            let said = await call("riscv_run", ["source": .string(Self.sum), "words": .string(bad)])["error"]?.string
            #expect(said == "words reads 64 words at most, from an address the memory of 65536 bytes has" || said == "words is \"address count\", whole numbers of 0 or more", "\(bad): \(said ?? "taken")")
        }
        #expect(await call("riscv_run", ["source": .string(Self.sum), "words": "65532 2"])["error"]?.string == "the memory has no address 0x00010000")
        #expect(await call("riscv_run", ["source": .string(Self.sum), "words": "0 64"])["error"] == nil)
    }

    @Test func aChipsHeatIsToldWhereItSettles() async {
        // 10 W through 0.5 K/W to the die, 0.2 to the sink and 1.5 to air of 25 °C: 40 °C at the sink, 42 at the die, 47 in the core.
        let chip: JSONValue = [
            "blocks": [["name": "core", "watts": 10, "kelvinsPerWatt": 0.5]],
            "stages": [["name": "die", "kelvinsPerWatt": 0.2], ["name": "sink", "kelvinsPerWatt": 1.5]],
        ]
        let found = await call("chip_heat", chip)
        #expect(found["settledC"] == ["core": 47, "die": 42, "sink": 40] && found["hottest"] == "core" && found["warming"] == nil, "\(found)")
        #expect(found["trust"]?.string?.hasPrefix("Heat as a circuit") == true)
        // In air of 40 °C everything is 15 K warmer; with no stages the block's way out leads to the air.
        var hot = chip
        if case .object(var members) = hot {
            members["airC"] = 40
            hot = .object(members)
        }
        #expect(await call("chip_heat", hot)["settledC"] == ["core": 62, "die": 57, "sink": 55])
        #expect(await call("chip_heat", ["blocks": [["name": "chip", "watts": 5, "kelvinsPerWatt": 8]], "airC": 20])["settledC"] == ["chip": 60])
        // Of two blocks the one with the longer way out is the hotter, though it makes less heat.
        let two = await call("chip_heat", ["blocks": [["name": "core", "watts": 10, "kelvinsPerWatt": 0.5], ["name": "cache", "watts": 4, "kelvinsPerWatt": 1.5]], "stages": [["name": "die", "kelvinsPerWatt": 1]]])
        #expect(two["settledC"] == ["core": 44, "cache": 45, "die": 39] && two["hottest"] == "cache")
    }

    @Test func aChipsWarmingIsFollowed() async {
        // 5 W in 0.25 J/K with 8 K/W to air of 20 °C: 60 °C in the end; after 10 s, five of its 2 s, 20 + 40 (1 − e^(−5)) = 59.73 °C;
        // nine tenths of the way after 2 ln 10 = 4.605 s, which the 5 ms steps tell as 4.61.
        let found = await call("chip_heat", ["blocks": [["name": "chip", "watts": 5, "kelvinsPerWatt": 8, "joulesPerKelvin": 0.25]], "airC": 20, "seconds": 10])
        #expect(found["settledC"] == ["chip": 60] && found["warming"] == ["chip": ["endC": 59.73, "secondsToNineTenths": 4.61]], "\(found)")
        // Followed for a second only, it has not got nine tenths of the way, and no time is told for that.
        let short = await call("chip_heat", ["blocks": [["name": "chip", "watts": 5, "kelvinsPerWatt": 8, "joulesPerKelvin": 0.25]], "airC": 20, "seconds": 1])
        #expect(short["warming"] == ["chip": ["endC": 35.74]], "\(short)")
        // A block that makes no heat goes nowhere.
        let idle = await call("chip_heat", ["blocks": [["name": "chip", "watts": 0, "kelvinsPerWatt": 8, "joulesPerKelvin": 0.25]], "seconds": 1])
        #expect(idle["warming"] == ["chip": ["endC": 25]] && idle["settledC"] == ["chip": 25])
    }

    @Test func aChipThatCannotBeIsToldWhy() async {
        let one: JSONValue = ["name": "core", "watts": 10, "kelvinsPerWatt": 0.5]
        #expect(await call("chip_heat", [:])["error"]?.string == "blocks lists the chip's blocks, one at least: {name, watts, kelvinsPerWatt}")
        #expect(await call("chip_heat", ["blocks": "core"])["error"]?.string == "blocks is a list of parts")
        #expect(await call("chip_heat", ["blocks": [one], "stages": 3])["error"]?.string == "stages is a list of parts")
        #expect(await call("chip_heat", ["blocks": [["watts": 10, "kelvinsPerWatt": 0.5]]])["error"]?.string == "every one of blocks needs a name")
        #expect(await call("chip_heat", ["blocks": [["name": "", "watts": 10, "kelvinsPerWatt": 0.5]]])["error"]?.string == "every one of blocks needs a name")
        #expect(await call("chip_heat", ["blocks": [["name": "core", "kelvinsPerWatt": 0.5]]])["error"]?.string == "core needs watts")
        #expect(await call("chip_heat", ["blocks": [["name": "core", "watts": 10]]])["error"]?.string == "core needs kelvinsPerWatt")
        #expect(await call("chip_heat", ["blocks": [one], "stages": [["name": "die"]]])["error"]?.string == "die needs kelvinsPerWatt")
        #expect(await call("chip_heat", ["blocks": [one], "seconds": 5])["error"]?.string == "core needs joulesPerKelvin")
        for seconds in [0, -1] {
            #expect(await call("chip_heat", ["blocks": [one], "seconds": .number(Double(seconds))])["error"]?.string?.hasSuffix("needs joulesPerKelvin") == true)
            let full: JSONValue = ["name": "core", "watts": 10, "kelvinsPerWatt": 0.5, "joulesPerKelvin": 1]
            #expect(await call("chip_heat", ["blocks": [full], "seconds": .number(Double(seconds))])["error"]?.string == "seconds is how long to follow the warming: above nought")
        }
        #expect(await call("chip_heat", ["blocks": [["name": "core", "watts": 10, "kelvinsPerWatt": 0]]])["error"]?.string == "core's way out needs a value above nought, not 0.0")
        #expect(await call("chip_heat", ["blocks": [one], "stages": [["name": "core", "kelvinsPerWatt": 1]]])["error"]?.string == "two parts are called core's way out")
    }

    @Test func theKindsComeWithACircuitAndAProgramThatWork() throws {
        // What a new circuit and a new program hold is a netlist that parses and a source that assembles.
        guard case .text(let netlist) = CircuitKinds.circuit.parameters[0].defaultValue, case .text(let source) = CircuitKinds.program.parameters[0].defaultValue else {
            Issue.record("the kinds' first parameters are words")
            return
        }
        #expect(abs((try CircuitNetlist.circuit(netlist).operatingPoint(at: 1).voltages["out"] ?? 0) - 5) < 1e-12)
        #expect(try RVAssembler.assemble(source).count == 6 && source == Self.sum)
    }
}
