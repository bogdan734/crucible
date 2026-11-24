import Foundation


/// A stream of random numbers that a seed fixes (SplitMix64), so that a search or a sample can be run again as it was.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) { state = seed }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    /// In [0, 1).
    mutating func uniform() -> Double { Double.random(in: 0..<1, using: &self) }

    /// Of mean 0 and spread 1 (Box and Muller).
    mutating func gaussian() -> Double {
        let (first, second) = (1 - uniform(), uniform())
        return (-2 * log(first)).squareRoot() * cos(2 * .pi * second)
    }
}
