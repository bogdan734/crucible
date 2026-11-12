import Foundation
import Testing

@testable import CrucibleEngine

/// The slider-crank of one cylinder: volumes, their rate, the piston's speed.
@Suite struct EngineGeometryTests {
    /// 86 x 86 mm, rod 143 mm, 10 : 1.
    private let square = EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 10)

    @Test func theVolumeRunsFromTheClearanceToItPlusTheSwept() {
        let swept = Double.pi / 4 * 0.086 * 0.086 * 0.086
        #expect(abs(square.displacement - swept) < 1e-15 && abs(square.clearance - swept / 9) < 1e-15)
        #expect(abs(square.volume(at: 0) - swept / 9) < 1e-15 && abs(square.volume(at: .pi) - swept * 10 / 9) < 1e-15)
        #expect(abs(square.volume(at: 0.7) - square.volume(at: -0.7)) < 1e-18, "the same on either side of top dead centre")
    }

    @Test func theRateOfVolumeIsItsDerivative() {
        for angle in stride(from: -3.0, through: 3.0, by: 0.37) {
            let step = 1e-6
            let difference = (square.volume(at: angle + step) - square.volume(at: angle - step)) / (2 * step)
            #expect(abs(square.volumeRate(at: angle) - difference) < 1e-9 * square.displacement, "\(angle)")
        }
    }

    @Test func thePistonMovesFastestNearHalfStroke() {
        // 6000 rpm: 2 S N / 60 = 17.2 m/s on average; a ω at 90° from the top, the rod's term being nil there.
        #expect(abs(square.meanPistonSpeed(rpm: 6000) - 17.2) < 1e-12)
        #expect(abs(square.pistonSpeed(at: .pi / 2, rpm: 6000) - 0.043 * 6000 * .pi / 30) < 1e-9)
        #expect(square.pistonSpeed(at: 0, rpm: 6000) == 0)
    }

    @Test func aCrankThatCannotTurnIsNamed() {
        #expect(square.problem() == nil)
        #expect(EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.04, compressionRatio: 10).problem() == "the rod must be longer than half the stroke")
        #expect(EngineGeometry(bore: 0.086, stroke: 0.086, rod: 0.143, compressionRatio: 1).problem() == "the compression ratio must be above 1")
        #expect(EngineGeometry(bore: 0, stroke: 0.086, rod: 0.143, compressionRatio: 10).problem() == "bore and stroke must be above 0")
    }
}
