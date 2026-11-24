import CrucibleCore
import Foundation
import Testing

@testable import CrucibleStudy

/// A search that spends real runs only on what a fast model, fitted to the runs so far, thinks best.
@Suite struct ScreeningTests {
    /// A steel cantilever 10 mm wide with 300 N at its tip, inputs its length and depth in mm: the stress 6 F L / (b h²) against the
    /// yield 250 MPa gives the safety factor, the one result a run says; the mass is in kg.
    private static func safety(_ x: [Double]) -> Double { 250 / (6 * 300 * x[0] / (10 * x[1] * x[1])) }
    private static func mass(_ x: [Double]) -> Double { 7.85e-6 * 10 * x[0] * x[1] }
    /// The mass, and 100 kg for each unit the safety falls short of 2.
    private static func cost(_ x: [Double], _ safety: Double) -> Double { mass(x) + 100 * max(0, 2 - safety) }

    private static let bounds = [200.0...300.0, 5.0...30.0]

    @Test func theLightestCantileverIsFoundInAThirdOfTheRunsOfASweep() async throws {
        // The lightest cantilever of 200 to 300 mm and 5 to 30 mm deep that holds a safety of 2 is the shortest one, 200 mm, 16.97 mm
        // deep, 0.2664 kg. A Latin hypercube of 60 runs comes within a few per cent of it (lightest of those that hold: see below);
        // the search, with 6 runs to begin with and four rounds of three more, 18 runs a third of the sweep's 60, comes within 2 % of
        // the sweep's best, and holds its safety.
        let sweep = LatinHypercube.points(count: 60, bounds: Self.bounds, seed: 11).map { (point: $0, cost: Self.cost($0, Self.safety($0))) }
        let best = sweep.map(\.cost).min() ?? .infinity
        var runs = 0
        let found = try await Screening(bounds: Self.bounds, seed: 5).minimize(initial: 6, rounds: 4, picks: 3, cost: Self.cost) { x in
            runs += 1
            return Self.safety(x)
        }
        #expect(runs == found.runs && runs <= 20, "\(runs) runs")
        #expect(found.cost <= best * 1.02 && found.result >= 2, "\(found.cost) kg against the sweep's \(best), safety \(found.result)")
        #expect(found.cost < 0.2664 * 1.03, "\(found.cost) kg against 0.2664 at the best")
    }

    @Test func aSeedGivesTheSameSearch() async throws {
        let first = try await Screening(bounds: Self.bounds, seed: 5).minimize(initial: 6, rounds: 2, picks: 2, cost: Self.cost) { Self.safety($0) }
        let again = try await Screening(bounds: Self.bounds, seed: 5).minimize(initial: 6, rounds: 2, picks: 2, cost: Self.cost) { Self.safety($0) }
        #expect(first == again)
    }

    @Test func noRunIsRepeatedAndEveryRunIsInsideTheBox() async throws {
        var asked: [[Double]] = []
        _ = try await Screening(bounds: Self.bounds, seed: 5).minimize(initial: 6, rounds: 4, picks: 3, cost: Self.cost) { x in
            asked.append(x)
            return Self.safety(x)
        }
        #expect(asked.count == Set(asked.map { $0.map { Int($0 * 1000) } }).count, "a run twice")
        #expect(asked.allSatisfy { (point: [Double]) -> Bool in Self.bounds.indices.allSatisfy { column in Self.bounds[column].contains(point[column]) } })
    }

    @Test func tooFewRunsToFitAModelAreRefused() async {
        await #expect(throws: RunDataset.Failure.self) {
            try await Screening(bounds: Self.bounds, seed: 1).minimize(initial: 2, rounds: 1, picks: 1, cost: Self.cost) { Self.safety($0) }
        }
        await #expect(throws: RunDataset.Failure.self) {
            try await Screening(bounds: Self.bounds, seed: 1).minimize(initial: 6, rounds: 1, picks: 0, cost: Self.cost) { Self.safety($0) }
        }
    }

    @Test func anErrorInARunComesOut() async {
        struct Failed: Error {}
        await #expect(throws: Failed.self) {
            try await Screening(bounds: Self.bounds, seed: 1).minimize(initial: 6, rounds: 1, picks: 1, cost: Self.cost) { _ in throw Failed() }
        }
    }
}
