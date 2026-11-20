import CrucibleCore
import Foundation
import Testing

@testable import CrucibleStudy

/// How well a fast model guesses runs it did not see: each fold of the runs guessed by a model fitted to the others.
@Suite struct SurrogateCheckTests {
    private static func data(_ x: [[Double]], _ y: [Double]) -> RunDataset {
        RunDataset(inputs: x[0].indices.map { ParameterPath(component: "model", key: ParamKey("p\($0)")) }, x: x, y: y)
    }

    @Test func aSmoothCurveIsGuessedWithinAPercent() throws {
        // (sin 3x + x + 2) thousands over [0, 2], 30 runs in five folds: each run guessed without its fold is within 1 % of it on
        // average, a share and not an amount, and within two spreads of the guess at 90 % of the runs or more.
        let runs = (0..<30).map { 2 * Double($0) / 29 }
        let check = try SurrogateCheck.of(Self.data(runs.map { [$0] }, runs.map { 1000 * (sin(3 * $0) + $0 + 2) }), folds: 5)
        #expect(check.meanError < 0.01, "\(check)")
        #expect(check.covered >= 0.9, "\(check)")
    }

    @Test func aRunNeverGuessesItself() throws {
        // A line through 10 runs and one run far off it: a model that saw that run would pass near it; the check, which never lets a
        // model see the run it guesses, misses it by most of the jump.
        let runs = (0..<11).map { Double($0) / 10 }
        let check = try SurrogateCheck.of(Self.data(runs.map { [$0] }, runs.map { $0 == 0.5 ? 11.5 : 1 + $0 }), folds: 11)
        #expect(check.meanError > 0.5 / 11, "\(check)")
    }

    @Test func noisyRunsAreCoveredByTheirScatter() throws {
        // 60 runs of 1 + x with a scatter of 0.05 (normal, drawn the same every time): a run's result lies within two spreads of its
        // guess at 90 % of the runs or more, as within two standard deviations; within one spread, as within one, far fewer would.
        var state: UInt64 = 2026
        func uniform() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (Double(state >> 11) + 0.5) / Double(1 << 53)
        }
        let runs = (0..<60).map { Double($0) / 59 }
        let results = runs.map { 1 + $0 + 0.05 * (-2 * log(uniform())).squareRoot() * cos(2 * Double.pi * uniform()) }
        let data = Self.data(runs.map { [$0] }, results)
        let check = try SurrogateCheck.of(data, folds: 5)
        #expect(check.covered >= 0.9, "\(check)")
    }

    @Test func foldsNeedRunsEnough() {
        // Five folds of three runs leave folds with nothing to guess.
        #expect(throws: RunDataset.Failure.self) { try SurrogateCheck.of(Self.data([[0], [1], [2]], [1, 2, 3]), folds: 5) }
    }
}
