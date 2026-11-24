import Foundation
import Testing

@testable import CrucibleStudy

/// The stream of random numbers a seed fixes, SplitMix64.
@Suite struct SeededGeneratorTests {
    @Test func seedZeroGivesTheReferenceStream() {
        // The first three numbers of SplitMix64 from 0, as Vigna's reference code gives them.
        var generator = SeededGenerator(seed: 0)
        #expect([generator.next(), generator.next(), generator.next()] == [0xE220_A839_7B1D_CDAF, 0x6E78_9E6A_A1B9_65F4, 0x06C4_5D18_8009_454F])
    }

    @Test func uniformNumbersFillTheUnitIntervalAndGaussianOnesHaveMeanZeroAndSpreadOne() {
        var generator = SeededGenerator(seed: 42)
        let uniform = (0..<100_000).map { _ in generator.uniform() }
        #expect(uniform.allSatisfy { $0 >= 0 && $0 < 1 } && abs(uniform.reduce(0, +) / 100_000 - 0.5) < 0.005)
        let normal = (0..<100_000).map { _ in generator.gaussian() }
        let mean = normal.reduce(0, +) / 100_000, spread = (normal.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / 100_000).squareRoot()
        #expect(abs(mean) < 0.02 && abs(spread - 1) < 0.02, "mean \(mean), spread \(spread)")
    }
}
