import Foundation

/// RV32I as a processor of five stages — fetch, decode, execute, memory, write back — followed cycle by cycle. An answer is passed
/// straight from the two stages ahead to the one that needs it; an instruction that needs what a load right before it reads waits
/// a cycle; a branch or a jump is settled in the execute stage, and when the fetch had gone the wrong way the two instructions
/// behind it are thrown out. An environment call or a breakpoint is the last instruction done: what was fetched behind it is
/// thrown out too. Caches, when it has them, hold the whole pipeline for a miss.
///
/// What it leaves in the registers and the memory must be what `RV32I` leaves: the pipeline changes when, never what.
public struct RVPipeline: Sendable {
    /// How the fetch guesses where to go after an instruction: always on to the next, or by what the instruction at that address
    /// did before — its target, and a count of two bits that a taken branch raises and one not taken lowers.
    public enum Predictor: Sendable, Equatable { case notTaken, twoBit }

    public struct Setup: Sendable, Equatable {
        public var memory = 1 << 16
        public var predictor = Predictor.notTaken
        public var instructionCache: RVCache.Setup?
        public var dataCache: RVCache.Setup?
        /// Cycles the pipeline stands for a block a cache has not got.
        public var missPenalty = 10

        public init() {}
    }

    public struct Counts: Sendable, Equatable {
        /// Clock cycles gone, instructions done, cycles waited for a load, and the times the two instructions behind one in the
        /// execute stage were thrown out, two cycles lost to each: after a wrong guess of the fetch, or after a fence.i.
        public var cycles = 0
        public var instructions = 0
        public var loadStalls = 0
        public var flushes = 0

        public var cyclesPerInstruction: Double { Double(cycles) / Double(max(instructions, 1)) }
    }

    private struct Fetched { let pc: UInt32, word: Result<UInt32, RVInstruction.Problem>, predicted: UInt32 }
    private struct Decoded { let pc: UInt32, instruction: Result<RVInstruction, RVInstruction.Problem>, a: UInt32, b: UInt32, predicted: UInt32 }
    private struct Executed { let pc: UInt32, instruction: RVInstruction, result: UInt32, stored: UInt32 }
    private struct Finished { let pc: UInt32, instruction: RVInstruction, value: UInt32 }

    public let setup: Setup
    public private(set) var registers = [UInt32](repeating: 0, count: 32)
    /// The address the fetch is at; once the program has stopped itself, the address of the instruction it stopped on.
    public private(set) var counter: UInt32 = 0
    public private(set) var memory: RVMemory
    public private(set) var counts = Counts()
    public private(set) var instructionCache: RVCache?
    public private(set) var dataCache: RVCache?

    private var fetched: Fetched?
    private var decoded: Decoded?
    private var executed: Executed?
    private var finished: Finished?
    /// What the instruction at an address did before: where it went, and how sure the guess of "taken" is, 0 to 3.
    private var seen: [UInt32: (target: UInt32, sure: Int)] = [:]
    /// True once an environment call or a breakpoint has been executed: nothing behind it is decoded or fetched.
    private var stopping = false

    public init(_ setup: Setup = Setup()) {
        self.setup = setup
        memory = RVMemory(bytes: setup.memory)
        instructionCache = setup.instructionCache.map { RVCache($0) }
        dataCache = setup.dataCache.map { RVCache($0) }
    }

    public mutating func load(_ words: [UInt32], at address: UInt32 = 0) throws(RVInstruction.Problem) { try memory.load(words, at: address) }

    /// Clocks the processor until the program stops itself or `limit` cycles have gone.
    public mutating func run(limit: Int) throws(RVInstruction.Problem) -> RV32I.Stop {
        while counts.cycles < limit { if let stop = try cycle() { return stop } }
        return .limit
    }

    /// One clock cycle: the stages from the last to the first, each taking what the stage behind it left a cycle ago.
    private mutating func cycle() throws(RVInstruction.Problem) -> RV32I.Stop? {
        counts.cycles += 1
        // Write back. An environment call or a breakpoint that gets here stops the processor on it: all before it is done.
        if let stage = finished {
            if stage.instruction.operation == .ecall || stage.instruction.operation == .ebreak {
                counter = stage.pc
                return stage.instruction.operation == .ecall ? .call : .breakpoint
            }
            if stage.instruction.rd != 0 { registers[stage.instruction.rd] = stage.value }
            counts.instructions += 1
        }
        // Memory.
        var finishing: Finished?
        if let stage = executed {
            var value = stage.result
            let bytes = stage.instruction.bytesMoved
            if bytes > 0 {
                if dataCache?.access(stage.result) == false { counts.cycles += setup.missPenalty }
                if stage.instruction.loads {
                    value = RVInstruction.loaded(stage.instruction.operation, try memory.read(bytes: bytes, at: stage.result))
                } else {
                    try memory.store(stage.stored, bytes: bytes, at: stage.result)
                }
            }
            finishing = Finished(pc: stage.pc, instruction: stage.instruction, value: value)
        }
        // Execute. What an instruction needs it takes from the stage ahead if that has it, else from the one after, else as read.
        // An instruction that leaves no answer has register 0 for its target, and register 0 is never taken from another.
        var executing: Executed?, redirect: UInt32?
        if let stage = decoded {
            let instruction = try stage.instruction.get()
            func latest(_ register: Int, _ read: UInt32) -> UInt32 {
                if register == 0 { return 0 }
                if let ahead = executed, ahead.instruction.rd == register { return ahead.result }
                if let done = finished, done.instruction.rd == register { return done.value }
                return read
            }
            let (a, b, immediate) = (latest(instruction.rs1, stage.a), latest(instruction.rs2, stage.b), UInt32(bitPattern: instruction.immediate))
            var next = stage.pc &+ 4, result: UInt32 = 0
            switch instruction.operation {
            case .lui: result = immediate
            case .auipc: result = stage.pc &+ immediate
            case .jal: (result, next) = (next, stage.pc &+ immediate)
            case .jalr: (result, next) = (next, (a &+ immediate) & ~1)
            case .beq, .bne, .blt, .bge, .bltu, .bgeu: if RVInstruction.taken(instruction.operation, a, b) { next = stage.pc &+ immediate }
            case .lb, .lh, .lw, .lbu, .lhu, .sb, .sh, .sw: result = a &+ immediate
            case .addi, .slti, .sltiu, .xori, .ori, .andi, .slli, .srli, .srai: result = RVInstruction.compute(instruction.operation, a, immediate)
            case .add, .sub, .sll, .slt, .sltu, .xor, .srl, .sra, .or, .and: result = RVInstruction.compute(instruction.operation, a, b)
            case .fence, .fenceI: break
            case .ecall, .ebreak: stopping = true
            }
            guard next % 4 == 0 else {
                throw RVInstruction.Problem(String(format: "the jump at 0x%08X goes to 0x%08X, which is no instruction's address", stage.pc, next))
            }
            learn(instruction, at: stage.pc, went: next)
            // What fence.i follows may have changed the instructions fetched behind it: they are fetched again.
            if next != stage.predicted || instruction.operation == .fenceI {
                redirect = next
                counts.flushes += 1
            }
            executing = Executed(pc: stage.pc, instruction: instruction, result: result, stored: b)
        }
        // Decode: the registers are read, after the write back above has written. Behind a load whose answer it needs, the
        // instruction waits here for a cycle. A word that is no instruction is no fault before its turn to be executed.
        var decoding: Decoded?, waits = false
        if redirect == nil, !stopping, let stage = fetched {
            let instruction: Result<RVInstruction, RVInstruction.Problem>
            do { instruction = .success(try RVInstruction(word: try stage.word.get())) } catch { instruction = .failure(error) }
            let needs = (try? instruction.get()).map { [$0.rs1, $0.rs2] } ?? [0, 0]
            if let load = try? decoded?.instruction.get(), load.loads, load.rd != 0, needs.contains(load.rd) {
                waits = true
                counts.loadStalls += 1
            } else {
                decoding = Decoded(pc: stage.pc, instruction: instruction, a: registers[needs[0]], b: registers[needs[1]], predicted: stage.predicted)
            }
        }
        // Fetch, unless an instruction waits ahead; after a wrong guess, from the right place in the next cycle.
        var fetching = waits ? fetched : nil
        if let target = redirect {
            counter = target
        } else if !waits, !stopping {
            let word: Result<UInt32, RVInstruction.Problem>
            do { word = .success(try memory.read(bytes: 4, at: counter)) } catch { word = .failure(error) }
            if case .success = word, instructionCache?.access(counter) == false { counts.cycles += setup.missPenalty }
            let guess = seen[counter].flatMap { setup.predictor == .twoBit && $0.sure >= 2 ? $0.target : nil } ?? counter &+ 4
            fetching = Fetched(pc: counter, word: word, predicted: guess)
            counter = guess
        }
        (fetched, decoded, executed, finished) = (fetching, decoding, executing, finishing)
        return nil
    }

    /// Notes what a branch or a jump at `pc` did: a jump always goes; a branch that went makes the next guess surer of going.
    private mutating func learn(_ instruction: RVInstruction, at pc: UInt32, went next: UInt32) {
        switch instruction.operation {
        case .jal, .jalr: seen[pc] = (next, 3)
        case .beq, .bne, .blt, .bge, .bltu, .bgeu:
            let taken = next != pc &+ 4, before = seen[pc]?.sure ?? 1
            seen[pc] = (pc &+ UInt32(bitPattern: instruction.immediate), taken ? min(before + 1, 3) : max(before - 1, 0))
        default: break
        }
    }
}
