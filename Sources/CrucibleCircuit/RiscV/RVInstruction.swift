import Foundation

/// One instruction of RISC-V's base set of 32 bits, RV32I (version 2.1 of the unprivileged specification: 40 instructions), or
/// Zifencei's fence.i, which the official tests of the base set use, as its word says it and as a word again.
public struct RVInstruction: Sendable, Equatable {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    public enum Operation: String, CaseIterable, Sendable {
        case lui, auipc, jal, jalr
        case beq, bne, blt, bge, bltu, bgeu
        case lb, lh, lw, lbu, lhu
        case sb, sh, sw
        case addi, slti, sltiu, xori, ori, andi, slli, srli, srai
        case add, sub, sll, slt, sltu, xor, srl, sra, or, and
        case fence, ecall, ebreak
        case fenceI = "fence.i"
    }

    /// How an instruction's word is laid out: which fields it has and where its immediate's bits lie.
    enum Format: Sendable { case register, immediate, store, branch, upper, jump }

    public var operation: Operation
    /// The registers' numbers, 0 where the instruction has none: one read from a word that leaves no answer has 0 for `rd`. And
    /// the immediate, sign-extended, a shift's amount for the shifts.
    public var rd: Int
    public var rs1: Int
    public var rs2: Int
    public var immediate: Int32

    public init(_ operation: Operation, rd: Int = 0, rs1: Int = 0, rs2: Int = 0, immediate: Int32 = 0) {
        (self.operation, self.rd, self.rs1, self.rs2, self.immediate) = (operation, rd, rs1, rs2, immediate)
    }

    /// The opcode, and the two function fields where the instruction has them.
    static func code(_ operation: Operation) -> (format: Format, opcode: UInt32, funct3: UInt32, funct7: UInt32) {
        switch operation {
        case .lui: (.upper, 0x37, 0, 0)
        case .auipc: (.upper, 0x17, 0, 0)
        case .jal: (.jump, 0x6F, 0, 0)
        case .jalr: (.immediate, 0x67, 0, 0)
        case .beq: (.branch, 0x63, 0, 0)
        case .bne: (.branch, 0x63, 1, 0)
        case .blt: (.branch, 0x63, 4, 0)
        case .bge: (.branch, 0x63, 5, 0)
        case .bltu: (.branch, 0x63, 6, 0)
        case .bgeu: (.branch, 0x63, 7, 0)
        case .lb: (.immediate, 0x03, 0, 0)
        case .lh: (.immediate, 0x03, 1, 0)
        case .lw: (.immediate, 0x03, 2, 0)
        case .lbu: (.immediate, 0x03, 4, 0)
        case .lhu: (.immediate, 0x03, 5, 0)
        case .sb: (.store, 0x23, 0, 0)
        case .sh: (.store, 0x23, 1, 0)
        case .sw: (.store, 0x23, 2, 0)
        case .addi: (.immediate, 0x13, 0, 0)
        case .slti: (.immediate, 0x13, 2, 0)
        case .sltiu: (.immediate, 0x13, 3, 0)
        case .xori: (.immediate, 0x13, 4, 0)
        case .ori: (.immediate, 0x13, 6, 0)
        case .andi: (.immediate, 0x13, 7, 0)
        case .slli: (.immediate, 0x13, 1, 0)
        case .srli: (.immediate, 0x13, 5, 0)
        case .srai: (.immediate, 0x13, 5, 0x20)
        case .add: (.register, 0x33, 0, 0)
        case .sub: (.register, 0x33, 0, 0x20)
        case .sll: (.register, 0x33, 1, 0)
        case .slt: (.register, 0x33, 2, 0)
        case .sltu: (.register, 0x33, 3, 0)
        case .xor: (.register, 0x33, 4, 0)
        case .srl: (.register, 0x33, 5, 0)
        case .sra: (.register, 0x33, 5, 0x20)
        case .or: (.register, 0x33, 6, 0)
        case .and: (.register, 0x33, 7, 0)
        case .fence: (.immediate, 0x0F, 0, 0)
        case .fenceI: (.immediate, 0x0F, 1, 0)
        case .ecall, .ebreak: (.immediate, 0x73, 0, 0)
        }
    }

    /// Whether the instruction is a shift by an amount written in it: its immediate field then holds the amount and a function code.
    var shiftsByAmount: Bool { [.slli, .srli, .srai].contains(operation) }

    /// The instruction `word` is; a word that is none of the forty is refused.
    public init(word: UInt32) throws(Problem) {
        let (opcode, funct3, funct7) = (word & 0x7F, word >> 12 & 7, word >> 25)
        let (rd, rs1, rs2) = (Int(word >> 7 & 31), Int(word >> 15 & 31), Int(word >> 20 & 31))
        let none = Problem(String(format: "no instruction of RV32I is the word 0x%08X", word))
        let candidates = Operation.allCases.filter { Self.code($0).opcode == opcode }
        guard let format = candidates.first.map({ Self.code($0).format }) else { throw none }
        let found: Operation?
        switch format {
        case .upper, .jump: found = candidates.first
        case .register: found = candidates.first { Self.code($0).funct3 == funct3 && Self.code($0).funct7 == funct7 }
        case .store, .branch: found = candidates.first { Self.code($0).funct3 == funct3 }
        case .immediate:
            if opcode == 0x73 {
                found = word == 0x73 ? .ecall : word == 0x0010_0073 ? .ebreak : nil
            } else if opcode == 0x13, funct3 == 1 || funct3 == 5 {
                found = candidates.first { Self.code($0).funct3 == funct3 && Self.code($0).funct7 == funct7 && $0 != .addi }
            } else {
                found = candidates.first { Self.code($0).funct3 == funct3 && !RVInstruction($0).shiftsByAmount }
            }
        }
        guard let operation = found else { throw none }
        let signed = Int32(bitPattern: word)
        switch format {
        case .register: self.init(operation, rd: rd, rs1: rs1, rs2: rs2)
        case .immediate:
            switch operation {
            // fence.i's fields are kept for finer fences to come: the base takes no notice of them.
            case .ecall, .ebreak, .fenceI: self.init(operation)
            // A fence's two register fields are kept for later use: the base set is told to take no notice of them.
            case .fence: self.init(operation, immediate: signed >> 20)
            case .slli, .srli, .srai: self.init(operation, rd: rd, rs1: rs1, immediate: Int32(rs2))
            default: self.init(operation, rd: rd, rs1: rs1, immediate: signed >> 20)
            }
        case .store: self.init(operation, rs1: rs1, rs2: rs2, immediate: (signed >> 25) << 5 | Int32(rd))
        case .branch:
            let low = Int32(word >> 8 & 15) << 1 | Int32(word >> 25 & 63) << 5 | Int32(word >> 7 & 1) << 11
            self.init(operation, rs1: rs1, rs2: rs2, immediate: (signed >> 31) << 12 | low)
        case .upper: self.init(operation, rd: rd, immediate: Int32(bitPattern: word & 0xFFFF_F000))
        case .jump:
            let low = Int32(word >> 21 & 1023) << 1 | Int32(word >> 20 & 1) << 11 | Int32(word >> 12 & 255) << 12
            self.init(operation, rd: rd, immediate: (signed >> 31) << 20 | low)
        }
    }

    /// The instruction's word. An immediate too wide for its field, or odd where the field has no lowest bit, is refused.
    public func encoded() throws(Problem) -> UInt32 {
        let (format, opcode, funct3, funct7) = Self.code(operation), value = UInt32(bitPattern: immediate)
        func fits(_ bits: Int32, even: Bool = false) throws(Problem) {
            guard immediate >= -(1 << (bits - 1)), immediate < 1 << (bits - 1), !even || immediate % 2 == 0 else {
                throw Problem("\(operation.rawValue) takes no immediate of \(immediate)")
            }
        }
        let fields = UInt32(rd) << 7 | funct3 << 12 | UInt32(rs1) << 15
        switch format {
        case .register: return opcode | fields | UInt32(rs2) << 20 | funct7 << 25
        case .immediate:
            if shiftsByAmount {
                guard 0...31 ~= immediate else { throw Problem("\(operation.rawValue) shifts by 0 to 31, not \(immediate)") }
                return opcode | fields | value << 20 | funct7 << 25
            }
            if operation == .ebreak { return 0x0010_0073 }
            try fits(12)
            return opcode | fields | value << 20
        case .store:
            try fits(12)
            return opcode | funct3 << 12 | UInt32(rs1) << 15 | UInt32(rs2) << 20 | (value & 31) << 7 | (value >> 5 & 127) << 25
        case .branch:
            try fits(13, even: true)
            let scattered = (value >> 1 & 15) << 8 | (value >> 5 & 63) << 25 | (value >> 11 & 1) << 7 | (value >> 12 & 1) << 31
            return opcode | funct3 << 12 | UInt32(rs1) << 15 | UInt32(rs2) << 20 | scattered
        case .upper:
            guard immediate & 0xFFF == 0 else { throw Problem("\(operation.rawValue) takes an immediate whose low 12 bits are nought, not \(immediate)") }
            return opcode | UInt32(rd) << 7 | value
        case .jump:
            try fits(21, even: true)
            return opcode | UInt32(rd) << 7 | (value >> 1 & 1023) << 21 | (value >> 11 & 1) << 20 | (value >> 12 & 255) << 12 | (value >> 20 & 1) << 31
        }
    }

    /// What an arithmetic instruction makes of `a`, its first register, and `b`, its second or its immediate.
    static func compute(_ operation: Operation, _ a: UInt32, _ b: UInt32) -> UInt32 {
        switch operation {
        case .addi, .add: a &+ b
        case .sub: a &- b
        case .slti, .slt: Int32(bitPattern: a) < Int32(bitPattern: b) ? 1 : 0
        case .sltiu, .sltu: a < b ? 1 : 0
        case .xori, .xor: a ^ b
        case .ori, .or: a | b
        case .andi, .and: a & b
        case .slli, .sll: a << (b & 31)
        case .srli, .srl: a >> (b & 31)
        case .srai, .sra: UInt32(bitPattern: Int32(bitPattern: a) >> Int32(b & 31))
        default: 0
        }
    }

    /// How many bytes a load or a store moves; none for the other instructions.
    var bytesMoved: Int {
        switch operation {
        case .lb, .lbu, .sb: 1
        case .lh, .lhu, .sh: 2
        case .lw, .sw: 4
        default: 0
        }
    }

    /// Whether the instruction is a load: it takes its answer from the memory, a stage later than the others have theirs.
    var loads: Bool { [.lb, .lh, .lw, .lbu, .lhu].contains(operation) }

    /// What a load puts in its register for the bytes `raw` it read: `lb` and `lh` fill the top with their sign.
    static func loaded(_ operation: Operation, _ raw: UInt32) -> UInt32 {
        switch operation {
        case .lb: UInt32(bitPattern: Int32(Int8(truncatingIfNeeded: raw)))
        case .lh: UInt32(bitPattern: Int32(Int16(truncatingIfNeeded: raw)))
        default: raw
        }
    }

    /// Whether a branch is taken with `a` and `b` in its two registers.
    static func taken(_ operation: Operation, _ a: UInt32, _ b: UInt32) -> Bool {
        switch operation {
        case .beq: a == b
        case .bne: a != b
        case .blt: Int32(bitPattern: a) < Int32(bitPattern: b)
        case .bge: Int32(bitPattern: a) >= Int32(bitPattern: b)
        case .bltu: a < b
        case .bgeu: a >= b
        default: false
        }
    }
}
