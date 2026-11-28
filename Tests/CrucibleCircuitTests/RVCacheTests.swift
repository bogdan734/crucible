import Foundation
import Testing

@testable import CrucibleCircuit

/// A cache as a list of the blocks it holds: which address is found and which is missed.
@Suite struct RVCacheTests {
    @Test func oneBlockToASetIsPutOutByAnyOther() {
        // Blocks of 16 bytes in four sets of one: 0 and 15 are one block; 16 is the next set's; 64 falls in the first set again and
        // puts 0 out, and 0 puts it out in turn.
        var direct = RVCache(.init(blockBytes: 16, sets: 4, ways: 1))
        #expect([0, 15, 16, 64, 0, 4, 68].map { direct.access($0) } == [false, true, false, false, false, true, false])
        #expect(direct.hits == 2 && direct.misses == 5 && direct.setup == .init(blockBytes: 16, sets: 4, ways: 1))
        #expect(RVCache.Setup() == .init(blockBytes: 16, sets: 16, ways: 1))
    }

    @Test func theBlockUsedLongestAgoGivesWay() {
        // Two blocks to a set: 0 and 32 both stay. A third block of the set puts out the one used longest ago: 0, used before 32.
        var paired = RVCache(.init(blockBytes: 16, sets: 2, ways: 2))
        #expect([0, 32, 0, 32].map { paired.access($0) } == [false, false, true, true])
        #expect([64, 32, 0].map { paired.access($0) } == [false, true, false])
        // Used again since, 0 stays and 32 goes.
        var used = RVCache(.init(blockBytes: 16, sets: 2, ways: 2))
        #expect([0, 32, 0, 64, 0, 32].map { used.access($0) } == [false, false, true, false, true, false])
        #expect(used.hits == 2 && used.misses == 4)
        // Four to a set, filled, and the first used again: a fifth puts out the second.
        var wide = RVCache(.init(blockBytes: 4, sets: 1, ways: 4))
        #expect([0, 4, 8, 12, 0, 16, 0, 8, 12, 16, 4].map { wide.access($0) } == [false, false, false, false, true, false, true, true, true, true, false])
    }
}
