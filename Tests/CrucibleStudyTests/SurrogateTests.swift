import CrucibleCore
import Foundation
import Testing

@testable import CrucibleStudy

/// The fast model learns a result from runs and says how sure it is: on known functions, its error at points it did not see and how
/// often the truth lies within two of its spreads.
@Suite struct SurrogateTests {
    /// The `index`-th point of Halton's sequence in `base`: points that fill a range without clumping, the same every time.
    private static func halton(_ index: Int, _ base: Int) -> Double {
        var (result, fraction, rest) = (0.0, 1.0, index)
        while rest > 0 {
            fraction /= Double(base)
            result += fraction * Double(rest % base)
            rest /= base
        }
        return result
    }

    private static func data(_ x: [[Double]], _ y: [Double]) -> RunDataset {
        RunDataset(inputs: x[0].indices.map { ParameterPath(component: "model", key: ParamKey("p\($0)")) }, x: x, y: y)
    }

    /// Branin's function, a standard test of global search: three minima of 0.398 and up to about 300 over [−5, 10] × [0, 15].
    private static func branin(_ x: [Double]) -> Double {
        let (a, b, c, r, s, t) = (1.0, 5.1 / (4 * Double.pi * Double.pi), 5 / Double.pi, 6.0, 10.0, 1 / (8 * Double.pi))
        return a * pow(x[1] - b * x[0] * x[0] + c * x[0] - r, 2) + s * (1 - t) * cos(x[0]) + s
    }

    @Test func aSmoothCurveIsLearnedAndItsSpreadCoversTheTruth() throws {
        // sin 3x + x over [0, 2] from 12 evenly spaced runs: at 60 points between them the model is within 0.005 of the curve (0.0014
        // when written), and the truth lies within two spreads at 57 or more of them (all 60).
        let curve: (Double) -> Double = { sin(3 * $0) + $0 }
        let runs = (0..<12).map { 2 * Double($0) / 11 }
        let model = try Surrogate.fit(Self.data(runs.map { [$0] }, runs.map(curve)))
        let unseen = (0..<60).map { 2 * (Double($0) + 0.5) / 60 }
        let answers = unseen.map { (model.predict([$0]), curve($0)) }
        let worst = answers.map { abs($0.0.mean - $0.1) }.max() ?? .infinity
        let covered = answers.filter { abs($0.0.mean - $0.1) <= 2 * $0.0.spread }.count
        #expect(worst < 0.005, "worst \(worst)")
        #expect(covered >= 57, "\(covered) of 60 within two spreads")
    }

    @Test func braninIsLearnedFromFortyRuns() throws {
        // From 40 Halton points the root mean square error at 200 others is under 8 % of the function's spread there (4.1 % when written;
        // 25 % from 20 runs, 0.6 % from 80), and the truth lies within two spreads at 90 % of them or more (194 of 200).
        func point(_ index: Int) -> [Double] { [-5 + 15 * Self.halton(index, 2), 15 * Self.halton(index, 3)] }
        let runs = (1...40).map(point), unseen = (41...240).map(point)
        let model = try Surrogate.fit(Self.data(runs, runs.map(Self.branin)))
        let truths = unseen.map(Self.branin), answers = unseen.map(model.predict)
        let mean = truths.reduce(0, +) / Double(truths.count)
        let spread = (truths.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Double(truths.count)).squareRoot()
        let error = (zip(answers, truths).map { ($0.mean - $1) * ($0.mean - $1) }.reduce(0, +) / Double(truths.count)).squareRoot()
        let covered = zip(answers, truths).filter { abs($0.mean - $1) <= 2 * $0.spread }.count
        #expect(error < 0.08 * spread, "error \(error) against the spread \(spread)")
        #expect(covered >= 180, "\(covered) of 200 within two spreads")
    }

    @Test func noiseIsNotFollowed() throws {
        // y = x over [0, 1] at 25 runs, each off the line by up to 0.05 one way or the other: the model keeps to the line within 0.015
        // (0.007 when written) and does not pass through each run.
        let runs = (0..<25).map { Double($0) / 24 }
        let noise = runs.indices.map { 0.05 * sin(Double($0) * 2.399_963) }
        let model = try Surrogate.fit(Self.data(runs.map { [$0] }, zip(runs, noise).map { $0 + $1 }))
        let unseen = (0..<50).map { (Double($0) + 0.5) / 50 }
        let worst = unseen.map { abs(model.predict([$0]).mean - $0) }.max() ?? .infinity
        #expect(worst < 0.015, "worst \(worst) off the line")
        #expect(zip(runs, noise).contains { abs(model.predict([$0.0]).mean - ($0.0 + $0.1)) > 0.01 }, "it passed through every noisy run")
    }

    @Test func anInputThatNeverMovesDoesNoHarm() throws {
        // Among a few runs picked from many, an input may not move: the model learns from the others and answers in numbers.
        let runs = (0..<8).map { Double($0) / 7 }
        let model = try Surrogate.fit(Self.data(runs.map { [$0, 5] }, runs.map { 2 * $0 }))
        let guess = model.predict([0.5, 5])
        #expect(abs(guess.mean - 1) < 0.01 && guess.spread.isFinite, "\(guess)")
    }

    @Test func farFromTheRunsItIsUnsure() throws {
        // The range is where the runs were; half the range beyond it the spread is fifty times or more what it is among the runs (540
        // times when written).
        let runs = (0..<10).map { 1 + Double($0) / 9 }
        let model = try Surrogate.fit(Self.data(runs.map { [$0] }, runs.map { $0 * $0 }))
        #expect(model.range == [1...2])
        let among = model.predict([1.55]).spread, beyond = model.predict([2.5]).spread
        #expect(beyond > 50 * among, "spread \(beyond) beyond against \(among) among the runs")
        // Far out, where no run reaches, its guess falls back to the runs' mean, not to nought.
        let average = runs.map { $0 * $0 }.reduce(0, +) / Double(runs.count)
        #expect(abs(model.predict([100]).mean - average) < 1e-6, "\(model.predict([100]).mean) against the runs' mean \(average)")
    }
}
