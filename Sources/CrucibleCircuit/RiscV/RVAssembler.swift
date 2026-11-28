import Foundation

/// Turns a program's text into RV32I's words. A line holds names ending in colons, an instruction with its operands after commas, and
/// a comment after `#`; several instructions on a line are parted by semicolons. Registers go by number (`x5`) or by their names
/// in the calling convention (`t0`, `a0`, `sp`); a load's or a store's address is written `8(sp)`; a branch or a jump goes to a
/// name, or by a number of bytes from itself. `.word` puts numbers or names' addresses in as they are.
///
/// Beside the forty instructions it takes the usual shorthands: `nop`, `li` (one instruction for a number of 12 bits, two for a
/// wider one), `la` (always two), `mv`, `not`, `neg`, `j`, `jr`, `ret`, `call`, `beqz`, `bnez`, `bgt`, `ble`, `bgtu`, `bleu`.
public enum RVAssembler {
    /// What the calling convention calls each register, by its number.
    public static let names = ["zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2", "s0", "s1"] + (0...7).map { "a\($0)" } + (2...11).map { "s\($0)" } + (3...6).map { "t\($0)" }

    /// The registers by every name they go by: their numbers, and what the calling convention calls them.
    static let registers: [String: Int] = {
        var registers = Dictionary(uniqueKeysWithValues: names.enumerated().map { ($1, $0) })
        for number in 0..<32 { registers["x\(number)"] = number }
        registers["fp"] = 8
        return registers
    }()

    /// The words of `source`, its first at the address `origin`.
    public static func assemble(_ source: String, at origin: UInt32 = 0) throws(RVInstruction.Problem) -> [UInt32] {
        // First the lines' names and sizes, so that every name has its address; then the words.
        var statements: [(name: String, operands: [String], address: UInt32)] = [], places: [String: UInt32] = [:]
        var address = origin
        // A line's comment is left out first; what is left may hold several instructions, parted by semicolons.
        for raw in source.split(separator: "\n").flatMap({ $0.prefix { $0 != "#" }.split(separator: ";") }) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            while let colon = line.firstIndex(of: ":") {
                places[line[..<colon].trimmingCharacters(in: .whitespaces)] = address
                line = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            }
            guard let space = line.firstIndex(where: \.isWhitespace) ?? (line.isEmpty ? nil : line.endIndex) else { continue }
            let name = line[..<space].lowercased()
            let operands = line[space...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            statements.append((name, operands, address))
            address &+= 4 * UInt32(try size(name, operands))
        }
        var words: [UInt32] = []
        for statement in statements { words += try encode(statement.name, statement.operands, at: statement.address, places: places) }
        return words
    }

    /// How many words a line makes.
    private static func size(_ name: String, _ operands: [String]) throws(RVInstruction.Problem) -> Int {
        switch name {
        case ".word": operands.count
        case "la": 2
        case "li": operands.count == 2 && (number(operands[1]).map { fitsTwelve($0) } ?? true) ? 1 : 2
        default: 1
        }
    }

    private static func encode(_ name: String, _ operands: [String], at address: UInt32, places: [String: UInt32]) throws(RVInstruction.Problem) -> [UInt32] {
        let line = ([name] + [operands.joined(separator: ", ")]).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        func wrong() -> RVInstruction.Problem { RVInstruction.Problem("this is no line of RV32I: \(line)") }
        func register(_ index: Int) throws(RVInstruction.Problem) -> Int {
            guard index < operands.count, let register = registers[operands[index].lowercased()] else { throw wrong() }
            return register
        }
        func value(_ index: Int) throws(RVInstruction.Problem) -> Int64 {
            guard index < operands.count, let value = number(operands[index]) ?? places[operands[index]].map({ Int64($0) }) else { throw wrong() }
            return value
        }
        func immediate(_ index: Int) throws(RVInstruction.Problem) -> Int32 {
            guard let narrow = Int32(exactly: try value(index)) else { throw wrong() }
            return narrow
        }
        /// The way from this line to a name, or the number of bytes written.
        func offset(_ index: Int) throws(RVInstruction.Problem) -> Int32 {
            guard index < operands.count else { throw wrong() }
            if let place = places[operands[index]] { return Int32(bitPattern: place &- address) }
            return try immediate(index)
        }
        /// An address written as `8(sp)`: the number, nought when left out, and the register.
        func based(_ index: Int) throws(RVInstruction.Problem) -> (offset: Int32, register: Int) {
            guard index < operands.count, let open = operands[index].firstIndex(of: "("), operands[index].hasSuffix(")") else { throw wrong() }
            let (text, inside) = (operands[index][..<open], operands[index][operands[index].index(after: open)...].dropLast())
            guard let base = registers[inside.lowercased()], let offset = text.isEmpty ? 0 : number(String(text)).flatMap({ Int32(exactly: $0) }) else { throw wrong() }
            return (offset, base)
        }
        func count(_ wanted: Int...) throws(RVInstruction.Problem) { guard wanted.contains(operands.count) else { throw wrong() } }
        /// A number of 32 bits as the upper 20 for `lui` and the 12 that `addi` adds to them.
        func split(_ number: Int64) -> (upper: Int32, lower: Int32) {
            let whole = Int32(truncatingIfNeeded: number), lower = (whole << 20) >> 20
            return (whole &- lower, lower)
        }
        var made: [RVInstruction]
        switch name {
        case ".word":
            var words: [UInt32] = []
            for index in operands.indices { words.append(UInt32(truncatingIfNeeded: try value(index))) }
            return words
        case "nop": made = [RVInstruction(.addi)]
        case "ecall", "ebreak", "fence", "fence.i": try count(0); made = [RVInstruction(RVInstruction.Operation(rawValue: name) ?? .fence)]
        case "li":
            try count(2)
            let number = try value(1)
            guard -2_147_483_648...4_294_967_295 ~= number else { throw wrong() }
            let parts = split(number)
            made = fitsTwelve(number)
                ? [RVInstruction(.addi, rd: try register(0), immediate: parts.lower)]
                : [RVInstruction(.lui, rd: try register(0), immediate: parts.upper), RVInstruction(.addi, rd: try register(0), rs1: try register(0), immediate: parts.lower)]
        case "la":
            try count(2)
            guard let place = places[operands[1]] else { throw wrong() }
            let parts = split(Int64(place))
            made = [RVInstruction(.lui, rd: try register(0), immediate: parts.upper), RVInstruction(.addi, rd: try register(0), rs1: try register(0), immediate: parts.lower)]
        case "mv": try count(2); made = [RVInstruction(.addi, rd: try register(0), rs1: try register(1))]
        case "not": try count(2); made = [RVInstruction(.xori, rd: try register(0), rs1: try register(1), immediate: -1)]
        case "neg": try count(2); made = [RVInstruction(.sub, rd: try register(0), rs2: try register(1))]
        case "j": try count(1); made = [RVInstruction(.jal, immediate: try offset(0))]
        case "call": try count(1); made = [RVInstruction(.jal, rd: 1, immediate: try offset(0))]
        case "jr": try count(1); made = [RVInstruction(.jalr, rs1: try register(0))]
        case "ret": try count(0); made = [RVInstruction(.jalr, rs1: 1)]
        case "beqz", "bnez":
            try count(2)
            made = [RVInstruction(name == "beqz" ? .beq : .bne, rs1: try register(0), immediate: try offset(1))]
        case "bgt", "ble", "bgtu", "bleu":
            try count(3)
            let swapped: [String: RVInstruction.Operation] = ["bgt": .blt, "ble": .bge, "bgtu": .bltu, "bleu": .bgeu]
            made = [RVInstruction(swapped[name] ?? .blt, rs1: try register(1), rs2: try register(0), immediate: try offset(2))]
        default:
            guard let operation = RVInstruction.Operation(rawValue: name) else { throw wrong() }
            switch RVInstruction.code(operation).format {
            case .register: try count(3); made = [RVInstruction(operation, rd: try register(0), rs1: try register(1), rs2: try register(2))]
            case .upper:
                try count(2)
                let upper = try value(1)
                guard 0...0xFFFFF ~= upper else { throw wrong() }
                made = [RVInstruction(operation, rd: try register(0), immediate: Int32(truncatingIfNeeded: upper << 12))]
            case .jump:
                try count(1, 2)
                made = [RVInstruction(operation, rd: operands.count == 2 ? try register(0) : 1, immediate: try offset(operands.count - 1))]
            case .branch: try count(3); made = [RVInstruction(operation, rs1: try register(0), rs2: try register(1), immediate: try offset(2))]
            case .store:
                try count(2)
                let place = try based(1)
                made = [RVInstruction(operation, rs1: place.register, rs2: try register(0), immediate: place.offset)]
            case .immediate:
                if operation == .jalr || RVInstruction.code(operation).opcode == 0x03 {
                    // `jalr ra, 8(t0)`, a load's `lw a0, 8(sp)`, or the bare `jalr t0`, which leaves its return in ra.
                    try count(operation == .jalr ? 1 : 2, 2)
                    if operands.count == 1 {
                        made = [RVInstruction(operation, rd: 1, rs1: try register(0))]
                    } else {
                        let place = try based(1)
                        made = [RVInstruction(operation, rd: try register(0), rs1: place.register, immediate: place.offset)]
                    }
                } else {
                    try count(3)
                    made = [RVInstruction(operation, rd: try register(0), rs1: try register(1), immediate: try immediate(2))]
                }
            }
        }
        var words: [UInt32] = []
        for instruction in made {
            do { words.append(try instruction.encoded()) } catch { throw RVInstruction.Problem("\(error.description): \(line)") }
        }
        return words
    }

    /// Whether a number, taken as 32 bits, is one that 12 bits with a sign hold: `0xFFFFF800` is −2048, and does.
    private static func fitsTwelve(_ number: Int64) -> Bool { -2048...2047 ~= Int32(truncatingIfNeeded: number) }

    /// A number written in tens, or in sixteens after `0x`, with or without a minus.
    private static func number(_ text: String) -> Int64? {
        let negative = text.hasPrefix("-"), digits = negative ? String(text.dropFirst()) : text
        let value = digits.lowercased().hasPrefix("0x") ? Int64(digits.dropFirst(2), radix: 16) : Int64(digits)
        return value.map { negative ? -$0 : $0 }
    }
}
