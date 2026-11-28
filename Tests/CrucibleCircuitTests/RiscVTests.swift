import Foundation
import Testing

@testable import CrucibleCircuit

/// RV32I as its words, as a machine that does them, and as programs put together from text.
@Suite struct RiscVTests {
    /// Assembles `source`, runs it from address 0 until it stops itself, and gives the machine.
    private func ran(_ source: String, limit: Int = 100_000) throws -> RV32I {
        var machine = RV32I()
        try machine.load(try RVAssembler.assemble(source))
        let stop = try machine.run(limit: limit)
        #expect(stop == .breakpoint, "the program did not reach its ebreak")
        return machine
    }

    @Test func knownWordsAreReadAndWrittenAlike() throws {
        // Lines whose words are known from the specification's layouts and from any disassembly of compiled code.
        let known: [(String, UInt32)] = [
            ("addi x1, x0, 5", 0x0050_0093), ("add x3, x1, x2", 0x0020_81B3), ("sub x3, x1, x2", 0x4020_81B3), ("lui x5, 0x12345", 0x1234_52B7),
            ("jal x1, 8", 0x0080_00EF), ("beq x1, x2, 8", 0x0020_8463), ("sw x2, 4(x1)", 0x0020_A223), ("lw x3, 4(x1)", 0x0040_A183),
            ("ret", 0x0000_8067), ("nop", 0x0000_0013), ("ecall", 0x0000_0073), ("ebreak", 0x0010_0073), ("srai x1, x1, 3", 0x4030_D093),
            ("addi sp, sp, -16", 0xFF01_0113), ("bne a0, zero, -4", 0xFE05_1EE3), ("jal x0, -8", 0xFF9F_F06F), ("sb a1, 0(a0)", 0x00B5_0023),
            ("lbu a2, 1(a1)", 0x0015_C603), ("slli t0, t0, 2", 0x0022_9293), ("auipc gp, 2", 0x0000_2197), ("jalr ra, 8(t0)", 0x0082_80E7),
            ("sltu a0, a1, a2", 0x00C5_B533), ("andi a0, a0, 255", 0x0FF5_7513),
        ]
        for (line, word) in known {
            #expect(try RVAssembler.assemble(line) == [word], "\(line)")
            #expect(try RVInstruction(word: word).encoded() == word, "\(line)")
        }
        // What the fields say: a store's immediate lies in two pieces, a branch's in four.
        #expect(try RVInstruction(word: 0x0020_A223) == RVInstruction(.sw, rs1: 1, rs2: 2, immediate: 4))
        #expect(try RVInstruction(word: 0xFE05_1EE3) == RVInstruction(.bne, rs1: 10, immediate: -4))
        #expect(try RVInstruction(word: 0xFF9F_F06F) == RVInstruction(.jal, immediate: -8))
        #expect(try RVInstruction(word: 0x1234_52B7) == RVInstruction(.lui, rd: 5, immediate: 0x1234_5000))
        #expect(try RVInstruction(word: 0x4030_D093) == RVInstruction(.srai, rd: 1, rs1: 1, immediate: 3))
        #expect(try RVInstruction(word: 0xFF01_0113) == RVInstruction(.addi, rd: 2, rs1: 2, immediate: -16))
    }

    @Test func everyInstructionComesBackFromItsWord() throws {
        // Each of the forty and fence.i with registers 7, 13 and 21 and the widest immediate its fields hold comes back as it went in.
        #expect(RVInstruction.Operation.allCases.count == 41)
        for operation in RVInstruction.Operation.allCases {
            let immediates: [Int32]
            let instruction: (Int32) -> RVInstruction
            switch RVInstruction.code(operation).format {
            case .register: (immediates, instruction) = ([0], { _ in RVInstruction(operation, rd: 7, rs1: 13, rs2: 21) })
            case .immediate where [.ecall, .ebreak, .fenceI].contains(operation): (immediates, instruction) = ([0], { _ in RVInstruction(operation) })
            case .immediate where operation == .fence: (immediates, instruction) = ([0, 1, -1, 2047, -2048], { RVInstruction(operation, immediate: $0) })
            case .immediate where RVInstruction(operation).shiftsByAmount: (immediates, instruction) = ([0, 1, 31], { RVInstruction(operation, rd: 7, rs1: 13, immediate: $0) })
            case .immediate: (immediates, instruction) = ([0, 1, -1, 2047, -2048], { RVInstruction(operation, rd: 7, rs1: 13, immediate: $0) })
            case .store: (immediates, instruction) = ([0, 1, -1, 2047, -2048], { RVInstruction(operation, rs1: 13, rs2: 21, immediate: $0) })
            case .branch: (immediates, instruction) = ([0, 2, -2, 4094, -4096], { RVInstruction(operation, rs1: 13, rs2: 21, immediate: $0) })
            case .upper: (immediates, instruction) = ([0, 4096, -4096, 0x7FFF_F000], { RVInstruction(operation, rd: 7, immediate: $0) })
            case .jump: (immediates, instruction) = ([0, 2, -2, 1_048_574, -1_048_576], { RVInstruction(operation, rd: 7, immediate: $0) })
            }
            for immediate in immediates {
                let made = instruction(immediate)
                #expect(try RVInstruction(word: try made.encoded()) == made, "\(operation) \(immediate)")
            }
        }
        // fence.i is 0x0000100F, its other fields kept for later too; the assembler writes it by its name.
        #expect(try RVInstruction(.fenceI).encoded() == 0x0000_100F && RVInstruction(word: 0x0007_908F) == RVInstruction(.fenceI))
        #expect(try RVAssembler.assemble("fence.i\nfence") == [0x0000_100F, 0x0000_000F])
        // A fence's word may name registers 7 and 13 in fields kept for later use: it is read as a fence without them.
        #expect(try RVInstruction(word: 0x0006_838F) == RVInstruction(.fence) && RVInstruction(.fence, rd: 7, rs1: 13).encoded() == 0x0006_838F)
    }

    @Test func aWordThatIsNoInstructionIsRefused() throws {
        // Noughts, ones, a multiply (not in the base set), a shift with a function code no shift has, a cache block's clean
        // (Zicbom, not in the base set), and a system call with a register named in it.
        for word: UInt32 in [0x0000_0000, 0xFFFF_FFFF, 0x0220_8033, 0x4020_9093, 0x0010_200F, 0x0000_00F3, 0x0000_3003] {
            #expect(throws: RVInstruction.Problem(String(format: "no instruction of RV32I is the word 0x%08X", word))) { try RVInstruction(word: word) }
        }
        // Immediates that do not fit their fields, or are odd where the field has no lowest bit.
        #expect(throws: RVInstruction.Problem("addi takes no immediate of 2048")) { try RVInstruction(.addi, rd: 1, immediate: 2048).encoded() }
        #expect(throws: RVInstruction.Problem("sw takes no immediate of -2049")) { try RVInstruction(.sw, immediate: -2049).encoded() }
        #expect(throws: RVInstruction.Problem("beq takes no immediate of 3")) { try RVInstruction(.beq, immediate: 3).encoded() }
        #expect(throws: RVInstruction.Problem("beq takes no immediate of 4096")) { try RVInstruction(.beq, immediate: 4096).encoded() }
        #expect(throws: RVInstruction.Problem("jal takes no immediate of 1048576")) { try RVInstruction(.jal, immediate: 1_048_576).encoded() }
        #expect(throws: RVInstruction.Problem("slli shifts by 0 to 31, not 32")) { try RVInstruction(.slli, immediate: 32).encoded() }
        #expect(throws: RVInstruction.Problem("lui takes an immediate whose low 12 bits are nought, not 5")) { try RVInstruction(.lui, immediate: 5).encoded() }
        #expect(throws: RVInstruction.Problem("auipc takes an immediate whose low 12 bits are nought, not 2048")) { try RVInstruction(.auipc, immediate: 2048).encoded() }
    }

    @Test func theMachineDoesWhatEachInstructionSays() throws {
        // Register 0 stays nought; comparisons with and without a sign; shifts that keep the sign and that do not, by the low five
        // bits of their amount; the upper immediate and the counter's own.
        let machine = try ran("""
                addi x0, x0, 5
                li t0, -1
                li t1, 1
                slt a0, t0, t1          # -1 < 1
                sltu a1, t0, t1         # 4294967295 < 1 is not
                slti a2, t0, 0
                sltiu a3, t1, 2
                li t2, 0x80000000
                srai a4, t2, 4
                srli a5, t2, 4
                li t3, 33
                sll a6, t1, t3          # by 33 is by 1
                sra a7, t2, t3
                lui s2, 0xABCDE
                auipc s3, 1             # this line is the 16th word: 60 + 4096
                xor s4, t0, t1
                or s5, t2, t1
                and s6, t0, t2
                sub s7, t1, t0
                ebreak
            """)
        let registers = machine.registers
        #expect(registers[0] == 0 && registers[10] == 1 && registers[11] == 0 && registers[12] == 1 && registers[13] == 1)
        #expect(registers[14] == 0xF800_0000 && registers[15] == 0x0800_0000 && registers[16] == 2 && registers[17] == 0xC000_0000)
        #expect(registers[18] == 0xABCD_E000 && registers[19] == 60 + 4096, "\(registers[19])")
        #expect(registers[20] == 0xFFFF_FFFE && registers[21] == 0x8000_0001 && registers[22] == 0x8000_0000 && registers[23] == 2)
        // The machine stands on its breakpoint, having done the 20 words before it: the `li` of 0x80000000 is two of them.
        #expect(machine.counter == 80 && machine.executed == 20)
    }

    @Test func bytesAndHalvesAreReadWithAndWithoutTheirSign() throws {
        // 0x8091A2B3 stored at 256: its lowest byte first. A byte or a half read with its sign fills the register's top with it.
        let machine = try ran("""
                li t0, 0x8091A2B3
                li a0, 256
                sw t0, 0(a0)
                lb a1, 0(a0)
                lbu a2, 0(a0)
                lh a3, 2(a0)
                lhu a4, 2(a0)
                lb a5, 1(a0)
                sb t0, 8(a0)
                sh t0, 12(a0)
                lw a6, 8(a0)
                lw a7, 12(a0)
                ebreak
            """)
        #expect(Array(machine.memory.bytes[256..<260]) == [0xB3, 0xA2, 0x91, 0x80])
        #expect(machine.registers[11] == 0xFFFF_FFB3 && machine.registers[12] == 0xB3 && machine.registers[13] == 0xFFFF_8091 && machine.registers[14] == 0x8091)
        #expect(machine.registers[15] == 0xFFFF_FFA2 && machine.registers[16] == 0xB3 && machine.registers[17] == 0xA2B3)
    }

    @Test func jumpsLeaveTheWayBack() throws {
        // A call leaves the next line's address in ra and a return goes there; a jump through a register drops the address's lowest
        // bit; a branch not taken goes on.
        let machine = try ran("""
                li a0, 5
                call double             # ra = 8
                call double
                la t0, odd
                addi t0, t0, 1
                jalr t1, 0(t0)          # to odd, though the address has its lowest bit set
                li a1, 99               # skipped
            odd:    beq a0, zero, never
                bne a0, zero, done
            never:  li a1, 77
            done:   ebreak
            double: add a0, a0, a0
                ret
            """)
        #expect(machine.registers[10] == 20 && machine.registers[11] == 0 && machine.registers[1] == 12 && machine.registers[6] == 28)
    }

    @Test func branchesCompareWithAndWithoutASign() throws {
        // −1 and 1: with a sign −1 is the less; without one it is the greatest number of 32 bits. A number is not less than itself
        // and is at least itself. Each branch that is taken sets a bit of a0.
        let machine = try ran("""
                    li t0, -1
                    li t1, 1
                    li a0, 0
                    blt t0, t1, one         # taken
                    j two
            one:    ori a0, a0, 1
            two:    bltu t0, t1, three      # not taken
                    j four
            three:  ori a0, a0, 2
            four:   bge t1, t0, five        # taken
                    j six
            five:   ori a0, a0, 4
            six:    bgeu t1, t0, seven      # not taken
                    j eight
            seven:  ori a0, a0, 8
            eight:  bgeu t1, t1, nine       # taken
                    j ten
            nine:   ori a0, a0, 16
            ten:    blt t1, t1, eleven      # not taken
                    j twelve
            eleven: ori a0, a0, 32
            twelve: bge t0, t0, last        # taken
                    j end
            last:   ori a0, a0, 64
            end:    ebreak
            """)
        #expect(machine.registers[10] == 1 + 4 + 16 + 64, "\(machine.registers[10])")
    }

    @Test func aMachineThatCannotGoOnSaysWhy() throws {
        // A jump to the middle of an instruction; a load past the memory's end; a word that is no instruction; an environment call,
        // on which the machine stays.
        var machine = RV32I(memory: 64)
        try machine.load(try RVAssembler.assemble("jal x0, 6"))
        #expect(throws: RVInstruction.Problem("the jump at 0x00000000 goes to 0x00000006, which is no instruction's address")) { try machine.step() }
        machine = RV32I(memory: 64)
        try machine.load(try RVAssembler.assemble("lw a0, 62(zero)"))
        #expect(throws: RVInstruction.Problem("the memory has no address 0x0000003E")) { try machine.step() }
        machine = RV32I(memory: 64)
        #expect(throws: RVInstruction.Problem("no instruction of RV32I is the word 0x00000000")) { try machine.step() }
        #expect(throws: RVInstruction.Problem("the memory has no address 0x00000040")) { try machine.load([1], at: 64) }
        machine.counter = 2
        #expect(throws: RVInstruction.Problem("0x00000002 is no instruction's address")) { try machine.step() }
        machine = RV32I(memory: 64)
        try machine.load(try RVAssembler.assemble("addi a0, zero, 1\necall\naddi a0, zero, 2"))
        #expect(try machine.run(limit: 10) == .call && machine.counter == 4 && machine.executed == 1 && machine.registers[10] == 1)
        #expect(try machine.run(limit: 0) == .limit)
    }

    @Test func programsComeToTheAnswersSwiftGets() throws {
        // The sum of 1 to 100; the greatest common divisor of 1071 and 462 by Euclid's subtraction; the twentieth number of
        // Fibonacci; 123 times 45 by shifting and adding.
        let sum = try ran("""
                li t0, 100
                li a0, 0
            loop:   add a0, a0, t0
                addi t0, t0, -1
                bnez t0, loop
                ebreak
            """)
        #expect(sum.registers[10] == UInt32((1...100).reduce(0, +)) && sum.executed == 2 + 300)
        let divisor = try ran("""
                li a0, 1071
                li a1, 462
            loop:   beq a0, a1, done
                blt a0, a1, less
                sub a0, a0, a1
                j loop
            less:   sub a1, a1, a0
                j loop
            done:   ebreak
            """)
        #expect(divisor.registers[10] == 21)
        let fibonacci = try ran("""
                li t0, 20
                li a0, 0
                li a1, 1
            loop:   add t1, a0, a1
                mv a0, a1
                mv a1, t1
                addi t0, t0, -1
                bgt t0, zero, loop
                ebreak
            """)
        var pair = (0, 1)
        for _ in 0..<20 { pair = (pair.1, pair.0 + pair.1) }
        #expect(fibonacci.registers[10] == UInt32(pair.0) && pair.0 == 6765)
        let product = try ran("""
                li a1, 123
                li a2, 45
                li a0, 0
            loop:   andi t0, a2, 1
                beqz t0, skip
                add a0, a0, a1
            skip:   slli a1, a1, 1
                srli a2, a2, 1
                bnez a2, loop
                ebreak
            """)
        #expect(product.registers[10] == 123 * 45)
    }

    @Test func aProgramSortsWordsAndCopiesBytesInItsMemory() throws {
        // Eight words after the program, sorted where they lie by swapping neighbours; then their 32 bytes copied 64 bytes on.
        let numbers: [Int32] = [34, -7, 1200, 0, 5, -2_000_000, 99, 5]
        let machine = try ran("""
                la s0, data
                li s1, 8
            outer:  li t0, 0                # swaps done in this pass
                li t1, 1
            inner:  bge t1, s1, passed
                slli t2, t1, 2
                add t2, t2, s0
                lw t3, -4(t2)
                lw t4, 0(t2)
                ble t3, t4, next
                sw t4, -4(t2)
                sw t3, 0(t2)
                li t0, 1
            next:   addi t1, t1, 1
                j inner
            passed: bnez t0, outer
                li t1, 32
                mv t2, s0
            copy:   lbu t3, 0(t2)
                sb t3, 64(t2)
                addi t2, t2, 1
                addi t1, t1, -1
                bnez t1, copy
                ebreak
            data:   .word 34, -7, 1200, 0, 5, -2000000, 99, 5
            """)
        let data = Int(machine.registers[8])
        let sorted = try (0..<8).map { Int32(bitPattern: try machine.memory.read(bytes: 4, at: UInt32(data + 4 * $0))) }
        let copied = try (0..<8).map { Int32(bitPattern: try machine.memory.read(bytes: 4, at: UInt32(data + 64 + 4 * $0))) }
        #expect(sorted == numbers.sorted() && copied == sorted, "\(sorted)")
    }

    @Test func aLineThatIsNotOneIsRefused() throws {
        for line in ["mul a0, a1, a2", "add a0, a1", "addi a0, a1, a2", "lw a0, a1", "li a0", "li a0, 4294967296", "beq a0, a1, nowhere", "lui a0, 0x100000", "sw a0, 8(q9)", "la a0, nowhere", "ret a0", "lw a0, 8(spx"] {
            #expect(throws: RVInstruction.Problem("this is no line of RV32I: \(line)")) { try RVAssembler.assemble(line) }
        }
        #expect(throws: RVInstruction.Problem("addi takes no immediate of 5000: addi a0, a0, 5000")) { try RVAssembler.assemble("addi a0, a0, 5000") }
        // Names, numbers of sixteens, the registers' two kinds of names, and an origin that names' addresses start from.
        #expect(try RVAssembler.assemble("start: j start", at: 0x100) == [0x0000_006F])
        #expect(try RVAssembler.assemble("la a0, here\nhere: .word here, 0x10, -1", at: 0x1000) == [0x0000_1537, 0x0085_0513, 0x1008, 0x10, 0xFFFF_FFFF])
        #expect(try RVAssembler.assemble("add fp, x8, s0") == [0x0084_0433])
        #expect(try RVAssembler.assemble("li a0, 2047\nli a0, -2048\nli a0, 2048").count == 4)
        // A number of 32 bits is the same written with its sign or without: 0xFFFFF800 is −2048, one instruction; 0x12345678 is
        // two, the upper part rounded up when the lower part's sign would take from it: 0xABCDEF00 is lui 0xABCDF and addi −256.
        #expect(try RVAssembler.assemble("li a0, 0xFFFFF800") == [0x8000_0513] && RVAssembler.assemble("li a0, 0x12345678") == [0x1234_5537, 0x6785_0513])
        #expect(try RVAssembler.assemble("li a0, 0xABCDEF00") == [0xABCD_F537, 0xF005_0513])
        // A wide `li` is two words: the jump after it goes back 8 bytes to reach it.
        #expect(try RVAssembler.assemble("start: li a0, 0x12345678\nj start")[2] == 0xFF9F_F06F)
        // The registers' names by their numbers, as the calling convention has them.
        #expect(RVAssembler.names.count == 32 && RVAssembler.names[0] == "zero" && RVAssembler.names[10] == "a0" && RVAssembler.names[31] == "t6")
        #expect(RVAssembler.names.enumerated().allSatisfy { RVAssembler.registers[$1] == $0 } && RVAssembler.registers["fp"] == 8)
        // Several instructions on a line, parted by semicolons; a semicolon in a comment parts nothing.
        #expect(try RVAssembler.assemble("li a0, 1; loop: addi a0, a0, 1 # one more; and again\n bnez a0, loop;ebreak") == RVAssembler.assemble("li a0, 1\nloop: addi a0, a0, 1\nbnez a0, loop\nebreak"))
        #expect(try RVAssembler.assemble("jr t0\nnot a0, a1\nneg a0, a1\njalr t0\njal 8\nfence") == [0x0002_8067, 0xFFF5_C513, 0x40B0_0533, 0x0002_80E7, 0x0080_00EF, 0x0000_000F])
        #expect(try RVAssembler.assemble("bgtu a0, a1, 8\nbleu a0, a1, 8\nble a0, a1, 8") == [0x00A5_E463, 0x00A5_F463, 0x00A5_D463])
    }
}
