import Foundation

/// Numbers that look random and are the same every run (SplitMix64), for the tests' matrices and the network's first weights.
struct Dice {
    var state: UInt64

    init(seed: UInt64) { state = seed }

    /// The next number, from nought up to one.
    mutating func next() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
    }

    /// A matrix of numbers of 8 bits, any of the 256.
    mutating func matrix(_ rows: Int, _ columns: Int) -> [[Int8]] {
        (0..<rows).map { _ in (0..<columns).map { _ in Int8(Int(next() * 256) - 128) } }
    }
}
