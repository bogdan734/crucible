import Foundation
import Testing

@testable import CrucibleCircuit

/// RV32I as a pipeline of five stages: what it leaves is what the reference machine leaves, and its cycles are those the hazards
/// and the caches cost.
@Suite struct RVPipelineTests {
    /// The sum of 1 to 100: two lines, then three a turn of the loop, 302 instructions before the breakpoint.
    private static let sum = """
            li t0, 100
            li a0, 0
        loop:
            add a0, a0, t0
            addi t0, t0, -1
            bnez t0, loop
            ebreak
        """

    /// A routine called ten times from one place: 1 + 10 · 5 instructions.
    private static let calls = """
            li s0, 10
        loop:
            call work
            addi s0, s0, -1
            bnez s0, loop
            ebreak
        work:
            addi a0, a0, 3
            ret
        """

    /// The same routine called from two places in turn, three times from each.
    private static let twoCallers = """
            li s0, 3
        loop:
            call work
            call work
            addi s0, s0, -1
            bnez s0, loop
            ebreak
        work:
            addi a0, a0, 3
            ret
        """

    /// A branch that goes as the ten low bits of 0x2E6 say, the lowest first: no, yes, yes, no, no, yes, yes, yes, no, yes. Five
    /// instructions a turn and one more when it does not go, 2 + 50 + 4 in all.
    private static let pattern = """
            li s0, 0x2E6
            li s1, 10
        loop:
            andi t0, s0, 1
            srli s0, s0, 1
            bnez t0, over
            addi a0, a0, 1
        over:
            addi s1, s1, -1
            bnez s1, loop
            ebreak
        """

    /// 64 words from 0x400 read in order, twice over: 2 + 2 · (2 + 64 · 4 + 2) instructions.
    private static let walk = """
            li s0, 0x400
            li t2, 2
        pass:
            mv t0, s0
            li t1, 64
        loop:
            lw t3, 0(t0)
            addi t0, t0, 4
            addi t1, t1, -1
            bnez t1, loop
            addi t2, t2, -1
            bnez t2, pass
            ebreak
        """

    /// Eight words at 100 sorted where they lie, by swapping neighbours until a pass swaps none, then copied byte by byte to 164.
    private static let sortAndCopy = """
            la s0, data
            li s1, 8
        outer:
            li t0, 0
            li t1, 1
        inner:
            bge t1, s1, passed
            slli t2, t1, 2
            add t2, t2, s0
            lw t3, -4(t2)
            lw t4, 0(t2)
            ble t3, t4, next
            sw t4, -4(t2)
            sw t3, 0(t2)
            li t0, 1
        next:
            addi t1, t1, 1
            j inner
        passed:
            bnez t0, outer
            li t1, 32
            mv t2, s0
        copy:
            lbu t3, 0(t2)
            sb t3, 64(t2)
            addi t2, t2, 1
            addi t1, t1, -1
            bnez t1, copy
            ebreak
        data:
            .word 34, -7, 1200, 0, 5, -2000000, 99, 5
        """

    /// The greatest common divisor of 1071 and 462 by taking the smaller from the larger: 21.
    private static let divisor = """
            li a0, 1071
            li a1, 462
        loop:
            beq a0, a1, done
            blt a0, a1, less
            sub a0, a0, a1
            j loop
        less:
            sub a1, a1, a0
            j loop
        done:
            ebreak
        """

    /// Bytes and halves with their signs and without, and a routine reached through an address read from a table.
    private static let bytesAndTable = """
            li t0, 0x8091A2B3
            li a0, 256
            sw t0, 0(a0)
            lb a1, 0(a0)
            lbu a2, 0(a0)
            lh a3, 2(a0)
            lhu a4, 2(a0)
            sb t0, 8(a0)
            sh t0, 12(a0)
            lw a6, 8(a0)
            add a7, a6, a1
            la t1, table
            lw t2, 4(t1)
            jalr ra, 0(t2)
            ebreak
        table:
            .word 0, last
        last:
            sltu s2, a1, a2
            slt s3, a1, a2
            bgeu a1, a2, back
            li s4, 9
        back:
            jr ra
        """

    /// What the other programs have none of: numbers made from the counter, and a fence, which has nothing to do here.
    private static let oddments = """
            auipc s6, 1
            fence
            auipc s7, 0xFFFFF
            lui s8, 0x12345
            xori s9, s8, -1
            ebreak
        """

    /// Runs `source` on the reference machine and on the pipeline, checks that both end alike, and gives the pipeline.
    @discardableResult private func agreed(_ source: String, _ setup: RVPipeline.Setup = .init(), sourceLocation: SourceLocation = #_sourceLocation) throws -> RVPipeline {
        let words = try RVAssembler.assemble(source)
        var (reference, pipeline) = (RV32I(memory: setup.memory), RVPipeline(setup))
        try reference.load(words)
        try pipeline.load(words)
        let (wanted, found) = (try reference.run(limit: 1_000_000), try pipeline.run(limit: 10_000_000))
        #expect(found == wanted && wanted == .breakpoint, sourceLocation: sourceLocation)
        #expect(pipeline.registers == reference.registers && pipeline.memory == reference.memory, "the registers or the memory differ", sourceLocation: sourceLocation)
        #expect(pipeline.counts.instructions == reference.executed && pipeline.counter == reference.counter, sourceLocation: sourceLocation)
        return pipeline
    }

    private func guessing() -> RVPipeline.Setup {
        var setup = RVPipeline.Setup()
        setup.predictor = .twoBit
        return setup
    }

    @Test func straightCodeTakesItsLengthAndTheFill() throws {
        // Six instructions that need nothing of each other and the breakpoint: the first is done in the fifth cycle, one more each
        // cycle after it, and the breakpoint stops the processor in the eleventh. Nothing waits, nothing is thrown out.
        let pipeline = try agreed(
            """
                li a0, 1
                li a1, 2
                li a2, 3
                li a3, 4
                li a4, 5
                li a5, 6
                ebreak
            """)
        #expect(pipeline.counts == .init(cycles: 11, instructions: 6, loadStalls: 0, flushes: 0))
        #expect(abs(pipeline.counts.cyclesPerInstruction - 11.0 / 6) < 1e-12 && RVPipeline.Counts().cyclesPerInstruction == 0)
        #expect(pipeline.setup == RVPipeline.Setup() && pipeline.setup.memory == 65536 && pipeline.setup.missPenalty == 10)
    }

    @Test func answersArePassedToTheInstructionsBehind() throws {
        // Each line needs the answer of the one before it, and of the one before that: they are passed from the two stages ahead,
        // and nothing waits. Of two answers for one register the later is taken. Register 0 is never passed on, though a line
        // names it as its target, nor is the address of the store before a line that reads it. A store, a branch and a jump take
        // what they need the same way: the branch goes, the one wrong guess of the run, and the jump, the lowest bit of its
        // address dropped, goes on to the line behind it, which is no wrong guess.
        let pipeline = try agreed(
            """
                li t0, 5
                addi t1, t0, 1
                add t2, t1, t0
                sub t3, t2, t1
                add t4, t3, t2
                addi x0, t4, 7
                add a0, x0, t4
                sw a0, 256(x0)
                li s2, 1
                li s2, 2
                add s3, s2, s2
                beq a0, t4, same
                li a1, 99
            same:
                addi a2, x0, 56
                jalr a3, 5(a2)
                ebreak
            """)
        #expect(pipeline.counts == .init(cycles: 14 + 5 + 2, instructions: 14, loadStalls: 0, flushes: 1), "\(pipeline.counts)")
        #expect([10, 11, 13, 19].map { pipeline.registers[$0] } == [16, 0, 60, 4] && pipeline.memory.bytes[256] == 16)
    }

    @Test func anInstructionWaitsACycleForTheLoadBeforeIt() throws {
        // The word a load reads is there a stage later than other answers: the line right behind it that needs the word waits one
        // cycle, whether it adds it or stores it. With a line between, nothing waits; nor when the line needs another register,
        // though the number written in it is the load's register's; nor behind a load into register 0, which is no answer.
        let pipeline = try agreed(
            """
                li t0, 77
                sw t0, 256(x0)
                lw t1, 256(x0)
                addi t2, t1, 1
                lw t3, 256(x0)
                sw t3, 260(x0)
                lw t4, 256(x0)
                nop
                addi t5, t4, 1
                lw t6, 256(x0)
                addi a0, t0, 31
                lw x0, 256(x0)
                addi a1, x0, 3
                ebreak
            """)
        #expect(pipeline.counts == .init(cycles: 13 + 5 + 2, instructions: 13, loadStalls: 2, flushes: 0), "\(pipeline.counts)")
        #expect([7, 30, 10, 11].map { pipeline.registers[$0] } == [78, 78, 108, 3])
    }

    @Test func aWrongGuessCostsTwoCycles() throws {
        // The sum of 1 to 100 is 302 instructions, and five more cycles fill the pipeline and stop it. Guessing "not taken", the
        // fetch is wrong the 99 times the loop's branch goes back: 302 + 5 + 2 · 99 cycles. Remembering what the branch did, it is
        // wrong the first time and the last: 302 + 5 + 2 · 2.
        #expect(try agreed(Self.sum).counts == .init(cycles: 505, instructions: 302, loadStalls: 0, flushes: 99))
        #expect(try agreed(Self.sum, guessing()).counts == .init(cycles: 311, instructions: 302, loadStalls: 0, flushes: 2))
        // A call and a return always go: guessing "not taken" is wrong at each of the ten, and at the nine turns of the loop;
        // remembering, each is wrong once and the loop's branch twice.
        let (blind, learned) = (try agreed(Self.calls), try agreed(Self.calls, guessing()))
        #expect(blind.counts == .init(cycles: 51 + 5 + 2 * 29, instructions: 51, loadStalls: 0, flushes: 29), "\(blind.counts)")
        #expect(learned.counts == .init(cycles: 51 + 5 + 2 * 4, instructions: 51, loadStalls: 0, flushes: 4) && learned.registers[10] == 30, "\(learned.counts)")
        // A return is guessed to go where it went last: called from two places in turn, it is wrong all six times. With the two
        // calls, wrong once each, and the loop's branch, wrong twice, that is ten; not remembering, 6 + 6 + 2.
        let (two, remembered) = (try agreed(Self.twoCallers), try agreed(Self.twoCallers, guessing()))
        #expect(two.counts.flushes == 14 && remembered.counts.flushes == 10 && remembered.registers[10] == 18, "\(two.counts) \(remembered.counts)")
    }

    @Test func twoBitsGuessABranchThroughOneSurprise() throws {
        // The branch goes: no, yes, yes, no, no, yes, yes, yes, no, yes. A count of two bits starts at 1 and guesses "taken" from 2
        // up: it is wrong on the 2nd, 3rd and 4th turns, on the 6th and 7th and on the 9th, and right on the 10th — one "no" after
        // three of "yes" does not change its mind. With the loop's own branch, wrong on its first turn and its last, that is 8 wrong
        // guesses; guessing "not taken" every time is wrong the 6 + 9 times a branch goes.
        let (blind, learned) = (try agreed(Self.pattern), try agreed(Self.pattern, guessing()))
        #expect(blind.counts == .init(cycles: 56 + 5 + 2 * 15, instructions: 56, loadStalls: 0, flushes: 15), "\(blind.counts)")
        #expect(learned.counts == .init(cycles: 56 + 5 + 2 * 8, instructions: 56, loadStalls: 0, flushes: 8) && learned.registers[10] == 4, "\(learned.counts)")
        // A loop walked twice: its branch is wrong on the first turn and at each way out, and right when the loop is entered
        // again; the branch round it is wrong both times. Not remembering: the 63 turns back of each walk and the one round them.
        #expect(try agreed(Self.walk).counts == .init(cycles: 522 + 5 + 2 * 127, instructions: 522, loadStalls: 0, flushes: 127))
        #expect(try agreed(Self.walk, guessing()).counts == .init(cycles: 522 + 5 + 2 * 5, instructions: 522, loadStalls: 0, flushes: 5))
    }

    @Test func whatWasFetchedOnTheWrongWayDoesNoHarm() throws {
        // Behind a taken branch lie words that are no instructions, and behind a jump a load from past the memory's end: they are
        // fetched and thrown out, and nothing is said.
        try agreed(
            """
                li a0, 1
                bnez a0, over
                .word 0, 0xFFFFFFFF
            over:
                j done
                lw a1, -4(x0)
            done:
                ebreak
            """)
        // In a memory no bigger than the program the fetch runs past its end behind the breakpoint, and that is no fault either.
        var tight = RVPipeline.Setup()
        tight.memory = 24
        #expect(try agreed(Self.sum, tight).counts.cycles == 505)
        // Nor is it a block for the cache to bring in: the program's 24 bytes are three blocks of 8, and three are missed.
        tight.instructionCache = .init(blockBytes: 8, sets: 4, ways: 1)
        #expect(try agreed(Self.sum, tight).instructionCache?.misses == 3)
    }

    @Test func codeThatChangesItselfNeedsAFenceI() throws {
        // A store puts a new instruction where the next but one lies: "addi a0, a0, 5" over "addi a0, a0, 1". The reference does
        // one instruction at a time and runs the new one. The pipeline has fetched the old one by the time the store writes; fence.i
        // throws it out and fetches it again, so the pipeline runs the new one too.
        let patched = try RVInstruction(.addi, rd: 10, rs1: 10, immediate: 5).encoded()
        let program = { (fence: String) in "la t0, target\nli t1, \(patched)\nsw t1, 0(t0)\n\(fence)\ntarget: addi a0, a0, 1\nebreak" }
        let fenced = try agreed(program("fence.i"))
        #expect(fenced.registers[10] == 5 && fenced.counts.flushes == 1)
        // Without it, the pipeline runs the instruction it fetched before the store: what real processors do, and why fence.i is.
        var reference = RV32I(), pipeline = RVPipeline()
        try reference.load(try RVAssembler.assemble(program("nop")))
        try pipeline.load(try RVAssembler.assemble(program("nop")))
        #expect(try reference.run(limit: 100) == .breakpoint && pipeline.run(limit: 100) == .breakpoint)
        #expect(reference.registers[10] == 5 && pipeline.registers[10] == 1)
    }

    @Test func aFaultIsSaidInItsTurn() throws {
        // On the way that is really taken, a word that is no instruction, a load or a store past the memory's end and a jump to
        // between two instructions stop the pipeline with the words the reference has for them; of two faults, the earlier line's.
        for bad in [".word 0", "lw a1, -4(x0)", "jal x0, 6", "sw a1, -4(x0)", "lw a1, -4(x0)\n.word 0", "sw a1, -4(x0)\njal x0, 6"] {
            let words = try RVAssembler.assemble("li a0, 1\n\(bad)\nebreak")
            var (reference, pipeline) = (RV32I(), RVPipeline())
            try reference.load(words)
            try pipeline.load(words)
            var said: [String] = []
            do { _ = try reference.run(limit: 100) } catch { said.append(error.description) }
            do { _ = try pipeline.run(limit: 100) } catch { said.append(error.description) }
            #expect(said.count == 2 && said[0] == said[1], "\(bad): \(said)")
        }
        // A program that runs off its end into noughts stops on them, and one that runs off the memory's end, there.
        var lost = RVPipeline()
        try lost.load(try RVAssembler.assemble("li a0, 1"))
        #expect(throws: RVInstruction.Problem("no instruction of RV32I is the word 0x00000000")) { try lost.run(limit: 100) }
        var small = RVPipeline.Setup()
        small.memory = 4
        var edge = RVPipeline(small)
        try edge.load(try RVAssembler.assemble("li a0, 1"))
        #expect(throws: RVInstruction.Problem("the memory has no address 0x00000004")) { try edge.run(limit: 100) }
    }

    @Test func aRunEndsAtACallABreakpointOrItsLimit() throws {
        // A program that never ends is left at its limit of cycles: the jump is fetched every third cycle, the noughts behind it
        // thrown out each time.
        var endless = RVPipeline()
        try endless.load(try RVAssembler.assemble("here: j here"))
        #expect(try endless.run(limit: 50) == .limit)
        #expect(endless.counts.cycles == 50 && endless.counts.flushes == 16 && endless.counts.instructions == 16, "\(endless.counts)")
        // An environment call stops the processor on it, the line before it done and the line behind it not; asked again, it is
        // still there.
        var calling = RVPipeline()
        try calling.load(try RVAssembler.assemble("li a0, 1\necall\nli a0, 2\nli a0, 3\nli a0, 4"))
        #expect(try calling.run(limit: 50) == .call)
        #expect(calling.counter == 4 && calling.registers[10] == 1 && calling.counts == .init(cycles: 6, instructions: 1, loadStalls: 0, flushes: 0))
        #expect(try calling.run(limit: 50) == .call)
        #expect(calling.counter == 4 && calling.registers[10] == 1 && calling.counts.instructions == 1)
    }

    @Test func everyProgramEndsAsTheReferenceDoes() throws {
        // With either guess of the fetch, and with caches or without: the same registers and memory as the reference.
        for program in [Self.sum, Self.calls, Self.twoCallers, Self.pattern, Self.walk, Self.sortAndCopy, Self.divisor, Self.bytesAndTable, Self.oddments] {
            for predictor in [RVPipeline.Predictor.notTaken, .twoBit] {
                for cached in [false, true] {
                    var setup = RVPipeline.Setup()
                    setup.predictor = predictor
                    if cached { (setup.instructionCache, setup.dataCache) = (.init(blockBytes: 8, sets: 4, ways: 2), .init(blockBytes: 4, sets: 2, ways: 1)) }
                    try agreed(program, setup)
                }
            }
        }
        // And the answers are the right ones: the words sorted and copied, the divisor, the bytes with their signs.
        let sorted = try agreed(Self.sortAndCopy)
        let words = try (0..<8).map { Int32(bitPattern: try sorted.memory.read(bytes: 4, at: UInt32(100 + 4 * $0))) }
        #expect(words == [-2_000_000, -7, 0, 5, 5, 34, 99, 1200] && sorted.memory.bytes[164..<196] == sorted.memory.bytes[100..<132], "\(words)")
        #expect(sorted.counts.loadStalls > 0 && sorted.counts.flushes > 0)
        #expect(try agreed(Self.divisor).registers[10] == 21)
        let bytes = try agreed(Self.bytesAndTable)
        #expect([11, 12, 13, 14, 16, 17, 18, 19, 20].map { bytes.registers[$0] } == [0xFFFF_FFB3, 0xB3, 0xFFFF_8091, 0x8091, 0xB3, 0x66, 0, 1, 0])
        #expect(bytes.registers[1] == 64 && bytes.counts.loadStalls == 2, "\(bytes.counts)")
        #expect(try agreed(Self.oddments).registers[22...25] == [0x1000, 0xFFFF_F008, 0x1234_5000, 0xEDCB_AFFF])
    }

    @Test func aWalkThroughAnArrayMissesOnceABlock() throws {
        // 64 words read in order, twice, through a cache of 16 blocks of 16 bytes: the first walk misses once a block, 16 times, and
        // the second finds everything. Each miss holds the pipeline 10 cycles: the cycles are those without the cache and 160 more.
        let bare = try agreed(Self.walk)
        var setup = RVPipeline.Setup()
        setup.dataCache = .init(blockBytes: 16, sets: 16, ways: 1)
        let cached = try agreed(Self.walk, setup)
        #expect(bare.dataCache == nil && bare.instructionCache == nil && cached.instructionCache == nil)
        #expect(cached.dataCache?.misses == 16 && cached.dataCache?.hits == 112 && cached.counts.cycles == bare.counts.cycles + 160, "\(cached.counts)")
        // With a cache for the instructions too, of blocks of 16 bytes: the program's 44 bytes are three blocks, missed once each.
        // The fetch stops behind the breakpoint, or it would run on into a fourth.
        setup.instructionCache = .init(blockBytes: 16, sets: 16, ways: 1)
        setup.missPenalty = 7
        let both = try agreed(Self.walk, setup)
        #expect(both.instructionCache?.misses == 3 && both.dataCache?.misses == 16 && both.counts.cycles == bare.counts.cycles + 7 * (16 + 3), "\(both.counts)")
        // A store looks its block up as a load does: the 32 bytes the sort's copy writes are two blocks nobody read before.
        var plain = RVPipeline.Setup()
        plain.dataCache = .init(blockBytes: 16, sets: 64, ways: 1)
        let copied = try agreed(Self.sortAndCopy, plain)
        // The words at 100 to 131 lie in blocks 6, 7 and 8, and the copy at 164 to 195 in blocks 10, 11 and 12.
        #expect(copied.dataCache?.misses == 6, "\(String(describing: copied.dataCache))")
    }

    @Test func twoArraysThatShareTheirSetsPutEachOtherOut() throws {
        // Two arrays 256 bytes apart, read turn by turn. In a cache of 16 sets of one block they fall on the same sets: every one of
        // the 128 reads misses. The same 256 bytes as 8 sets of two keep both: 32 misses, one a block.
        let turns = """
                li s0, 0x400
                li t1, 64
            loop:
                lw t3, 0(s0)
                lw t4, 256(s0)
                addi s0, s0, 4
                addi t1, t1, -1
                bnez t1, loop
                ebreak
            """
        var setup = RVPipeline.Setup()
        setup.dataCache = .init(blockBytes: 16, sets: 16, ways: 1)
        #expect(try agreed(turns, setup).dataCache?.misses == 128)
        setup.dataCache = .init(blockBytes: 16, sets: 8, ways: 2)
        #expect(try agreed(turns, setup).dataCache?.misses == 32)
    }
}
