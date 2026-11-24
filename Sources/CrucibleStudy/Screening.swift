import CrucibleCore
import Foundation

/// A search for the cheapest design that spends real runs only on what a fast model thinks best: a first few runs by Latin hypercube
/// make the model, then in each round the strategy of `CMAES` searches the model for the cheapest guess, the best few guesses that
/// lie apart from every run so far are run for real, and the model is fitted again to all the runs.
public struct Screening: Sendable {
    public struct Outcome: Sendable, Equatable {
        /// The cheapest run, its result and its cost.
        public let point: [Double]
        public let result: Double
        public let cost: Double
        /// The runs made, the first few included.
        public let runs: Int
    }

    private let bounds: [ClosedRange<Double>]
    private let seed: UInt64

    public init(bounds: [ClosedRange<Double>], seed: UInt64) { (self.bounds, self.seed) = (bounds, seed) }

    /// The cheapest run of `rounds` rounds of `picks` runs after `initial`, `cost` what a design is worth from its inputs and the one
    /// result a run (`measure`) gives, to be as small as it can; a run that fails ends the search with its error. It goes on the actor
    /// that calls it, so that what it measures may be that actor's.
    public func minimize(
        isolation: isolated (any Actor)? = #isolation, initial: Int, rounds: Int, picks: Int, cost: ([Double], Double) -> Double,
        measure: ([Double]) async throws -> Double
    ) async throws -> Outcome {
        guard initial > bounds.count, picks >= 1 else {
            throw RunDataset.Failure(description: "a search needs more first runs than inputs to fit a model to, and at least one run a round")
        }
        let inputs = bounds.indices.map { ParameterPath(component: "design", key: ParamKey("p\($0)")) }
        var runs: [(point: [Double], result: Double)] = []
        for point in LatinHypercube.points(count: initial, bounds: bounds, seed: seed) { runs.append((point, try await measure(point))) }
        for round in 0..<rounds {
            let model = try Surrogate.fit(RunDataset(inputs: inputs, x: runs.map(\.point), y: runs.map(\.result)))
            let cheapest = runs.min { cost($0.point, $0.result) < cost($1.point, $1.result) }?.point ?? runs[0].point
            var guesses: [(point: [Double], cost: Double)] = []
            _ = CMAES(bounds: bounds, seed: seed &+ UInt64(round) &+ 1).minimize(from: cheapest, budget: 2000) { point in
                let guess = cost(point, model.predict(point).mean)
                guesses.append((point, guess))
                return guess
            }
            // The cheapest guess may lie close to a run (an optimum on an edge is only reached so) but not on it; the rest of the
            // round's runs lie apart from every run, to teach the model more than one corner.
            var chosen: [[Double]] = []
            for guess in guesses.sorted(by: { $0.cost < $1.cost }) where chosen.count < picks {
                let apart = chosen.isEmpty ? 0.001 : 0.02
                if (runs.map(\.point) + chosen).allSatisfy({ distance(guess.point, $0) > apart }) { chosen.append(guess.point) }
            }
            if chosen.isEmpty { break }
            for point in chosen { runs.append((point, try await measure(point))) }
        }
        let best = runs.min { cost($0.point, $0.result) < cost($1.point, $1.result) } ?? runs[0]
        return Outcome(point: best.point, result: best.result, cost: cost(best.point, best.result), runs: runs.count)
    }

    /// Between two points in the unit box: each input's range scaled to 0...1.
    private func distance(_ first: [Double], _ second: [Double]) -> Double {
        var total = 0.0
        for (index, range) in bounds.enumerated() {
            let width = range.upperBound - range.lowerBound
            let apart = width > 0 ? (first[index] - second[index]) / width : 0
            total += apart * apart
        }
        return total.squareRoot()
    }
}
