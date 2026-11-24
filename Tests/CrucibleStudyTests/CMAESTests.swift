import Foundation
import Testing

@testable import CrucibleStudy

/// The covariance matrix adaptation evolution strategy on functions whose least values are known.
@Suite struct CMAESTests {
    @Test func theSphereIsSolvedToMachineNoise() {
        // Five inputs in [−5, 5], start in a corner: a sphere's least, 0 at the origin, within 1e-10 inside 2000 evaluations.
        let search = CMAES(bounds: Array(repeating: -5.0...5.0, count: 5), seed: 1)
        let result = search.minimize(from: Array(repeating: 4.0, count: 5), budget: 2000) { (x: [Double]) -> Double in x.reduce(0) { $0 + $1 * $1 } }
        #expect(result.value < 1e-10 && result.evaluations <= 2000, "\(result.value) after \(result.evaluations)")
    }

    @Test func rosenbrocksValleyIsFollowedToItsEnd() {
        // The banana valley of Rosenbrock's function in five inputs, least 0 at (1, 1, 1, 1, 1): within 1e-8 inside 20 000 evaluations
        // and the point within 1e-4 of the valley's end.
        func rosenbrock(_ x: [Double]) -> Double {
            var total = 0.0
            for index in 0..<(x.count - 1) {
                let valley = x[index + 1] - x[index] * x[index], across = 1 - x[index]
                total += 100 * valley * valley + across * across
            }
            return total
        }
        let search = CMAES(bounds: Array(repeating: -2.0...2.0, count: 5), seed: 2)
        let result = search.minimize(from: Array(repeating: -1.2, count: 5), budget: 20_000, rosenbrock)
        #expect(result.value < 1e-8 && result.point.allSatisfy { abs($0 - 1) < 1e-4 }, "\(result.value) at \(result.point)")
    }

    @Test func anEllipsoidAMillionTimesLongerThanItIsWideNeedsItsShapeLearned() {
        // Ten inputs, the function's scale growing from 1 to 1000 along them, so its sets of equal value are ellipsoids 10^6 times
        // longer in one direction than in another: with the shape of the distribution learned (the sum of the paths' squares, rank one,
        // and of the best samples', rank mu) it comes within 1e-8 inside 8000 evaluations, 5900 at the most for three seeds, where
        // the best samples alone take 11 000.
        func ellipsoid(_ x: [Double]) -> Double {
            var total = 0.0
            for (index, value) in x.enumerated() {
                let scale = pow(1000.0, Double(index) / Double(x.count - 1))
                total += scale * scale * value * value
            }
            return total
        }
        for seed in [1, 2, 3] as [UInt64] {
            let result = CMAES(bounds: Array(repeating: -5.0...5.0, count: 10), seed: seed).minimize(from: Array(repeating: 3.0, count: 10), budget: 8000, ellipsoid)
            #expect(result.value < 1e-8, "seed \(seed): \(result.value) after \(result.evaluations)")
        }
    }

    @Test func aBigPopulationFindsRastriginsFloorAmongItsHills() {
        // Rastrigin's 5-input function has some 10^5 local least values round its 0 at the origin: with a population of 100 the search
        // reaches it, within 1e-6, inside 60 000 evaluations.
        func rastrigin(_ x: [Double]) -> Double {
            var total = 10 * Double(x.count)
            for value in x { total += value * value - 10 * cos(2 * .pi * value) }
            return total
        }
        let search = CMAES(bounds: Array(repeating: -5.12...5.12, count: 5), seed: 3, population: 100)
        let result = search.minimize(from: Array(repeating: 3.0, count: 5), budget: 60_000, rastrigin)
        #expect(result.value < 1e-6, "\(result.value) after \(result.evaluations)")
    }

    @Test func aLeastOnTheEdgeIsReachedAndNothingIsAskedOutsideTheBox() {
        // A sphere centred at 3 in a box of [−1, 1]: the least inside is at the corner (1, 1, 1), value 12, and no point asked is outside.
        var outside = 0
        let search = CMAES(bounds: Array(repeating: -1.0...1.0, count: 3), seed: 4)
        let result = search.minimize(from: [0, 0, 0], budget: 3000) { x in
            if x.contains(where: { abs($0) > 1 }) { outside += 1 }
            return x.reduce(0) { (total: Double, value: Double) -> Double in total + (value - 3) * (value - 3) }
        }
        #expect(outside == 0 && abs(result.value - 12) < 1e-6 && result.point.allSatisfy { abs($0 - 1) < 1e-6 }, "\(result.value) at \(result.point), \(outside) outside")
    }

    @Test func aSeedGivesTheSameSearchAndAnotherSeedAnother() {
        let sphere: ([Double]) -> Double = { (x: [Double]) -> Double in x.reduce(0) { $0 + $1 * $1 } }
        let bounds = Array(repeating: -5.0...5.0, count: 3)
        let (first, again, other) = (
            CMAES(bounds: bounds, seed: 1).minimize(from: [3, 3, 3], budget: 300, sphere), CMAES(bounds: bounds, seed: 1).minimize(from: [3, 3, 3], budget: 300, sphere),
            CMAES(bounds: bounds, seed: 2).minimize(from: [3, 3, 3], budget: 300, sphere)
        )
        #expect(first == again && first != other)
    }

    @Test func theBudgetIsKeptAndAnErrorInTheFunctionComesOut() {
        struct Failed: Error {}
        var asked = 0
        let counted = CMAES(bounds: [-1.0...1.0, -1.0...1.0], seed: 1).minimize(from: [0.5, 0.5], budget: 100) { _ in asked += 1; return Double(asked) }
        #expect(asked <= 100 && counted.evaluations == asked, "\(asked) asked")
        #expect(throws: Failed.self) { try CMAES(bounds: [-1.0...1.0], seed: 1).minimize(from: [0], budget: 50) { _ in throw Failed() } }
    }

    @Test func aSearchStartedAtTheLeastKeepsIt() {
        // Started on the least of a sphere, the search cannot end worse than it began.
        let result = CMAES(bounds: [-1.0...1.0, -1.0...1.0], seed: 1).minimize(from: [0, 0], budget: 200) { (x: [Double]) -> Double in x.reduce(0) { $0 + $1 * $1 } }
        #expect(result.value < 1e-12)
    }
}
