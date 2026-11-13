import Foundation

/// A repeatable source of noise: SplitMix64 (Steele, Lea and Flood, 2014) for uniform numbers, Box and Muller for normal ones, so a seed
/// gives the same readings, gusts or draws every run.
public struct WorldNoise: Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed }

    /// Uniform in (0, 1).
    public mutating func uniform() -> Double {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return (Double(z >> 11) + 0.5) / 9_007_199_254_740_992
    }

    /// Normal with nought mean and `sigma`.
    public mutating func gaussian(_ sigma: Double) -> Double {
        sigma * (-2 * log(uniform())).squareRoot() * cos(2 * .pi * uniform())
    }

    /// Three of them.
    public mutating func vector(_ sigma: Double) -> SIMD3<Double> { SIMD3(gaussian(sigma), gaussian(sigma), gaussian(sigma)) }
}
