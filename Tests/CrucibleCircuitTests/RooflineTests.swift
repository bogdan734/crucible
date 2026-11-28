import Foundation
import Testing

@testable import CrucibleCircuit

/// The roofline: the lower of what a machine computes and what its memory feeds it.
@Suite struct RooflineTests {
    @Test func theRateIsTheLowerOfTheTwoBounds() {
        // 64 operations a cycle at best and 16 bytes a cycle: work of half an operation to a byte gets 8 a cycle, of one 16, of
        // four the full 64, and of ten no more than that.
        let roofline = Roofline(peak: 64, bandwidth: 16)
        #expect([0.5, 1, 4, 10].map { roofline.rate(intensity: $0) } == [8, 16, 64, 64])
        #expect(Roofline(peak: 9, bandwidth: .infinity).rate(intensity: 0.001) == 9)
    }
}
