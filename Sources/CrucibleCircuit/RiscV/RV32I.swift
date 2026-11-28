import Foundation

/// A machine that does what RV32I says, one instruction at a time, with nothing of how a processor is built: the reference a
/// processor's model is checked against. Its memory starts at address 0 and is little-endian; register 0 is always nought.
public struct RV32I: Sendable, Equatable {
    /// Why a run ended: the program asked its environment for something, reached a breakpoint, or used its instructions up.
    public enum Stop: Sendable, Equatable { case call, breakpoint, limit }

    public var registers = [UInt32](repeating: 0, count: 32)
    /// The address of the instruction to do next.
    public var counter: UInt32 = 0
    public private(set) var memory: RVMemory
    /// Instructions done so far.
    public private(set) var executed = 0

    public init(memory bytes: Int = 1 << 16) { memory = RVMemory(bytes: bytes) }

    /// Puts `words` in the memory from `address` on.
    public mutating func load(_ words: [UInt32], at address: UInt32 = 0) throws(RVInstruction.Problem) { try memory.load(words, at: address) }

    /// Does one instruction. An environment call or a breakpoint is not done: the machine stays on it and says so.
    public mutating func step() throws(RVInstruction.Problem) -> Stop? {
        guard counter % 4 == 0 else { throw RVInstruction.Problem(String(format: "0x%08X is no instruction's address", counter)) }
        let instruction = try RVInstruction(word: try memory.read(bytes: 4, at: counter))
        let (a, b, immediate) = (registers[instruction.rs1], registers[instruction.rs2], UInt32(bitPattern: instruction.immediate))
        var next = counter &+ 4, result: UInt32?
        switch instruction.operation {
        case .ecall: return .call
        case .ebreak: return .breakpoint
        // With no cache of instructions to bring up to date, fence.i has nothing to do here.
        case .fence, .fenceI: break
        case .lui: result = immediate
        case .auipc: result = counter &+ immediate
        case .jal: (result, next) = (next, counter &+ immediate)
        case .jalr: (result, next) = (next, (a &+ immediate) & ~1)
        case .beq, .bne, .blt, .bge, .bltu, .bgeu: if RVInstruction.taken(instruction.operation, a, b) { next = counter &+ immediate }
        case .lb, .lh, .lw, .lbu, .lhu:
            result = RVInstruction.loaded(instruction.operation, try memory.read(bytes: instruction.bytesMoved, at: a &+ immediate))
        case .sb, .sh, .sw: try memory.store(b, bytes: instruction.bytesMoved, at: a &+ immediate)
        case .addi, .slti, .sltiu, .xori, .ori, .andi, .slli, .srli, .srai: result = RVInstruction.compute(instruction.operation, a, immediate)
        case .add, .sub, .sll, .slt, .sltu, .xor, .srl, .sra, .or, .and: result = RVInstruction.compute(instruction.operation, a, b)
        }
        guard next % 4 == 0 else { throw RVInstruction.Problem(String(format: "the jump at 0x%08X goes to 0x%08X, which is no instruction's address", counter, next)) }
        if let result, instruction.rd != 0 { registers[instruction.rd] = result }
        counter = next
        executed += 1
        return nil
    }

    /// Does instructions until the program stops itself or `limit` of them are done.
    public mutating func run(limit: Int) throws(RVInstruction.Problem) -> Stop {
        for _ in 0..<limit { if let stop = try step() { return stop } }
        return .limit
    }
}
