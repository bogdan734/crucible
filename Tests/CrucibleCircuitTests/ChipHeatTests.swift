import Foundation
import Testing

@testable import CrucibleCircuit

/// A chip's heat on its way out to the air: where each part settles, and how fast it gets there.
@Suite struct ChipHeatTests {
    private let chip = ChipHeat(
        blocks: [.init(name: "core", watts: 10, resistance: 0.5, capacity: 0.01), .init(name: "cache", watts: 4, resistance: 1.5, capacity: 0.02)],
        stages: [.init(name: "die", resistance: 0.2, capacity: 0.5), .init(name: "case", resistance: 0.3, capacity: 10), .init(name: "sink", resistance: 1.5, capacity: 200)],
        ambient: 300)

    private func close(_ found: [String: Double], _ wanted: [String: Double]) -> Bool {
        found.count == wanted.count && wanted.allSatisfy { abs((found[$0.key] ?? .nan) - $0.value) < 1e-9 }
    }

    private func refusal(_ chip: ChipHeat) -> String? {
        do {
            _ = try chip.steady()
            return nil
        } catch { return error.description }
    }

    @Test func settledEachPartStandsAboveTheAirByItsWattsTimesTheWayOut() throws {
        // 14 W in all leave through the sink's 1.5 K/W, the case's 0.3 and the die's 0.2: 21, 4.2 and 2.8 K, one on top of another,
        // over air of 300 K. Each block stands above the die by its own watts times its own way out: 5 K and 6 K.
        let found = try chip.steady()
        #expect(close(found, ["sink": 321, "case": 325.2, "die": 328, "core": 333, "cache": 334]), "\(found)")
        // With no stages a block's way out leads straight to the air; with no blocks nothing is above it.
        let bare = ChipHeat(blocks: [.init(name: "chip", watts: 5, resistance: 8, capacity: 0.25)], stages: [], ambient: 293.15)
        #expect(abs((try bare.steady()["chip"] ?? 0) - 333.15) < 1e-9)
        var idle = chip
        idle.blocks = []
        #expect(try idle.steady().allSatisfy { abs($0.value - 300) < 1e-9 } && idle.steady().count == 3)
        #expect(try ChipHeat(blocks: [], stages: [], ambient: 300).steady().isEmpty)
        // A part may be called as the solver calls its own: "air", or "0".
        let named = ChipHeat(blocks: [.init(name: "0", watts: 2, resistance: 1, capacity: 1)], stages: [.init(name: "air", resistance: 3, capacity: 1)], ambient: 250)
        #expect(close(try named.steady(), ["0": 258, "air": 256]))
    }

    @Test func oneLumpWarmsByItsExponent() throws {
        // 5 W in a lump of 0.25 J/K with 8 K/W to the air: 40 K above it in the end, and on the way 40 (1 − e^(−t/τ)) with τ = 2 s.
        let bare = ChipHeat(blocks: [.init(name: "chip", watts: 5, resistance: 8, capacity: 0.25)], stages: [], ambient: 293.15)
        let found = try bare.warming(step: 0.01, until: 10)
        let line = try #require(found.kelvins["chip"])
        #expect(found.times.count == 1001 && line.count == 1001 && abs(line[0] - 293.15) < 1e-9 && found.kelvins.count == 1 && abs(found.times[1000] - 10) < 1e-12)
        let off = zip(line, found.times).map { abs($0 - 293.15 - 40 * (1 - exp(-$1 / 2))) }.max() ?? .infinity
        #expect(off < 0.005 * 40 && off < 0.002, "\(off)")
        // After one τ it is 63.2 % of the way.
        #expect(abs((line[200] - 293.15) / 40 - (1 - exp(-1))) < 1e-4)
    }

    @Test func aDieOnASinkWarmsFastThenSlowly() throws {
        // 20 W in a die of 2 J/K, 0.5 K/W from a sink of 100 J/K, 2 K/W from the air. The die's and the sink's temperatures above
        // the air are each a steady part and two exponents, whose rates are the roots of
        // s² + s (1/R₁C₁ + 1/R₁C₂ + 1/R₂C₂) + 1/(R₁C₁R₂C₂) = 0: one near a second, the die catching up with the sink, and one
        // near 200 s, the two warming together. The die starts rising at P/C₁ and the sink at nought.
        let (power, r1, c1, r2, c2) = (20.0, 0.5, 2.0, 2.0, 100.0)
        let chip = ChipHeat(blocks: [.init(name: "die", watts: power, resistance: r1, capacity: c1)], stages: [.init(name: "sink", resistance: r2, capacity: c2)], ambient: 300)
        let sum = 1 / (r1 * c1) + 1 / (r1 * c2) + 1 / (r2 * c2), root = (sum * sum - 4 / (r1 * c1 * r2 * c2)).squareRoot()
        let (slow, fast) = ((-sum + root) / 2, (-sum - root) / 2)
        let (dieEnd, sinkEnd) = (power * (r1 + r2), power * r2)
        let dieSlow = (power / c1 + dieEnd * fast) / (slow - fast), sinkSlow = -sinkEnd * fast / (fast - slow)
        func die(_ time: Double) -> Double { dieEnd + dieSlow * exp(slow * time) + (-dieEnd - dieSlow) * exp(fast * time) }
        func sink(_ time: Double) -> Double { sinkEnd + sinkSlow * exp(slow * time) + (-sinkEnd - sinkSlow) * exp(fast * time) }
        #expect(abs(-1 / fast - 0.98) < 0.01 && abs(-1 / slow - 204) < 1 && abs(die(0)) < 1e-9 && abs(sink(0)) < 1e-9)
        let found = try chip.warming(step: 0.02, until: 600)
        let (dieLine, sinkLine) = (try #require(found.kelvins["die"]), try #require(found.kelvins["sink"]))
        let dieOff = zip(dieLine, found.times).map { abs($0 - 300 - die($1)) }.max() ?? .infinity
        let sinkOff = zip(sinkLine, found.times).map { abs($0 - 300 - sink($1)) }.max() ?? .infinity
        #expect(dieOff < 0.005 * dieEnd && sinkOff < 0.005 * sinkEnd && dieOff < 0.01, "\(dieOff) \(sinkOff)")
        // After 600 s, three of the slow times, both are within a twentieth of where they settle: 50 K and 40 K above the air.
        #expect(abs(dieLine[30000] - 350) < 2.5 && abs(sinkLine[30000] - 340) < 2.5 && dieLine[30000] < 350)
        #expect(close(try chip.steady(), ["die": 350, "sink": 340]))
    }

    @Test func aPartThatCannotBeIsRefused() {
        var noCapacity = chip
        noCapacity.stages[1].capacity = 0
        #expect(refusal(noCapacity) == "case's heat capacity needs a value above nought, not 0.0")
        var noWay = chip
        noWay.blocks[0].resistance = -1
        #expect(refusal(noWay) == "core's way out needs a value above nought, not -1.0")
        var twice = chip
        twice.blocks[1].name = "die"
        #expect(refusal(twice) == "two parts are called die's way out")
        #expect(throws: Circuit.Problem("a run through time needs a step above nought and an end no sooner than one step, not 0.0 s and 1.0 s")) {
            try chip.warming(step: 0, until: 1)
        }
        #expect(refusal(chip) == nil)
    }
}
