import Testing

@testable import CrucibleGPU

@Suite struct GPUPacingTests {
    @Test func restLeavesTheOthersTheirShare() {
        #expect(GPUPacing.rest(afterBusy: 0.09, share: 1) == 0)
        #expect(GPUPacing.rest(afterBusy: 0.09, share: 0.5) == 0.09)
        #expect(abs(GPUPacing.rest(afterBusy: 0.09, share: 2.0 / 3) - 0.045) < 1e-12)
        #expect(GPUPacing.rest(afterBusy: 0, share: 0.5) == 0)
    }

    /// A share outside 0.1 ... 1 is clamped: a job never rests more than nine times as long as it worked.
    @Test func shareIsClamped() {
        #expect(GPUPacing.rest(afterBusy: 1, share: 0) == 9)
        #expect(GPUPacing.rest(afterBusy: 1, share: 7) == 0)
    }
}
