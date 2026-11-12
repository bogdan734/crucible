import Foundation
import Testing

@testable import CrucibleCAD

/// A weld's fatigue life by EN 1993-1-9 against gate W1 of `docs/research/2026-11-12-s10-life-note.md` §2.5; no FreeCAD.
@Suite struct CADWeldRulesTests {
    private typealias Rules = CADWeldRules

    @Test func categorySeventyOneUnderAHundredMegapascalsLastsSevenHundredThousandCycles() throws {
        // N = 2e6 (Δσ_C / (γ Δσ))³: 7.16e5 cycles without the partial factor, 4.71e5 with γ = 1.15.
        let bare = try #require(Rules.life(range: 100e6, category: 71e6, gamma: 1)), factored = try #require(Rules.life(range: 100e6, category: 71e6))
        #expect(abs(bare - 7.158e5) / 7.158e5 < 1e-3 && abs(factored - 4.707e5) / 4.707e5 < 1e-3, "\(bare), \(factored)")
    }

    @Test func belowTheConstantAmplitudeLimitTheLineSteepensAndBelowTheCutOffNothingWears() throws {
        // Δσ_D = 0.737 Δσ_C at 5e6 cycles, slope 5 below it; Δσ_L = 0.549 Δσ_D at 1e8, no damage under it.
        let limit = 0.737 * 71e6
        let atLimit = try #require(Rules.life(range: limit, category: 71e6, gamma: 1))
        #expect(abs(atLimit - 5e6) / 5e6 < 2e-3, "the two lines meet at 5e6 cycles: \(atLimit)")
        let below = try #require(Rules.life(range: 0.8 * limit, category: 71e6, gamma: 1))
        #expect(abs(below - 5e6 * pow(1 / 0.8, 5)) / below < 1e-9, "\(below)")
        #expect(Rules.life(range: 0.5 * limit, category: 71e6, gamma: 1) == nil, "under the cut-off the weld lasts")
        let atCutOff = try #require(Rules.life(range: 0.549 * limit * 1.0001, category: 71e6, gamma: 1))
        #expect(abs(atCutOff - 1e8) / 1e8 < 5e-3, "the code rounds (1/20)^(1/5) to 0.549: \(atCutOff)")
    }

    @Test func shearWearsAlongASlopeOfFive() throws {
        // N = 2e6 (Δτ_C / (γ Δτ))⁵ to the cut-off 0.457 Δτ_C at 1e8 cycles; category 80 for shear.
        let life = try #require(Rules.shearLife(range: 100e6, category: 80e6, gamma: 1))
        #expect(abs(life - 2e6 * pow(0.8, 5)) / life < 1e-9)
        #expect(Rules.shearLife(range: 0.45 * 80e6, category: 80e6, gamma: 1) == nil && Rules.shearLife(range: 0.46 * 80e6, category: 80e6, gamma: 1) != nil)
        // Both at once add by Miner: a cycle takes 1/N of each.
        let both = try #require(Rules.combined(normal: 1e6, shear: 2e6))
        #expect(abs(both - 1.0 / (1.0 / 1e6 + 1.0 / 2e6)) < 1e-6)
        #expect(Rules.combined(normal: nil, shear: nil) == nil && Rules.combined(normal: 3e5, shear: nil) == 3e5)
        // One alone is itself, not the reciprocal of its reciprocal, which rounds: 1 / (1 / 470678.4651620826) is not it.
        let lone = 470678.4651620826
        #expect(1 / (1 / lone) != lone && Rules.combined(normal: lone, shear: nil) == lone && Rules.combined(normal: nil, shear: lone) == lone)
    }
}
