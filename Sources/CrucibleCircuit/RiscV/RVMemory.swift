import Foundation

/// A machine's memory: bytes from address 0, a number's lowest byte first.
public struct RVMemory: Sendable, Equatable {
    public private(set) var bytes: [UInt8]

    public init(bytes count: Int) { bytes = [UInt8](repeating: 0, count: count) }

    /// Puts `words` in from `address` on.
    public mutating func load(_ words: [UInt32], at address: UInt32 = 0) throws(RVInstruction.Problem) {
        for (index, word) in words.enumerated() { try store(word, bytes: 4, at: address &+ UInt32(4 * index)) }
    }

    /// The `count` bytes at `address` as a number.
    public func read(bytes count: Int, at address: UInt32) throws(RVInstruction.Problem) -> UInt32 {
        guard Int(address) + count <= bytes.count else { throw RVInstruction.Problem(String(format: "the memory has no address 0x%08X", address)) }
        return (0..<count).reduce(0) { $0 | UInt32(bytes[Int(address) + $1]) << UInt32(8 * $1) }
    }

    public mutating func store(_ value: UInt32, bytes count: Int, at address: UInt32) throws(RVInstruction.Problem) {
        guard Int(address) + count <= bytes.count else { throw RVInstruction.Problem(String(format: "the memory has no address 0x%08X", address)) }
        for byte in 0..<count { bytes[Int(address) + byte] = UInt8(truncatingIfNeeded: value >> UInt32(8 * byte)) }
    }
}
