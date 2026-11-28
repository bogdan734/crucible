import Foundation

/// A cache between a processor and its memory: sets of blocks, as many ways to a set, the block least lately used given up for
/// a new one. It keeps no data, only which blocks it holds: enough to tell a hit from a miss.
public struct RVCache: Sendable, Equatable {
    public struct Setup: Sendable, Equatable {
        /// Bytes to a block and the number of sets, each a power of two; and the blocks a set holds.
        public var blockBytes: Int
        public var sets: Int
        public var ways: Int

        public init(blockBytes: Int = 16, sets: Int = 16, ways: Int = 1) { (self.blockBytes, self.sets, self.ways) = (blockBytes, sets, ways) }
    }

    public let setup: Setup
    public private(set) var hits = 0
    public private(set) var misses = 0
    /// Each set's blocks by their numbers, the most lately used last.
    private var held: [[UInt32]]

    public init(_ setup: Setup) {
        self.setup = setup
        held = [[UInt32]](repeating: [], count: setup.sets)
    }

    /// Looks up the block `address` lies in, and on a miss brings it in: true when it was there.
    public mutating func access(_ address: UInt32) -> Bool {
        let block = address / UInt32(setup.blockBytes), set = Int(block % UInt32(setup.sets))
        if let place = held[set].firstIndex(of: block) {
            held[set].remove(at: place)
            held[set].append(block)
            hits += 1
            return true
        }
        if held[set].count == setup.ways { held[set].removeFirst() }
        held[set].append(block)
        misses += 1
        return false
    }
}
