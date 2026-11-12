import Foundation
import Testing

@testable import CrucibleCAD

/// A screw's tightening by VDI 2230 Part 1 (2015) in closed form, against the hand numbers of `docs/research/2026-11-12-s10-life-note.md`
/// §3.3 and gate B4; no FreeCAD.
@Suite struct CADBoltRulesTests {
    private typealias Rules = CADBoltRules

    @Test func anM8HasTheAreaAndPitchOfTheStandards() throws {
        // ISO 261 coarse pitches; stress area π/4 ((d2 + d3)/2)², d2 = d − 0.6495 P, d3 = d − 1.2269 P: 36.6 mm² for M8.
        #expect(Rules.coarsePitch(diameter: 0.008) == 0.00125 && Rules.coarsePitch(diameter: 0.012) == 0.00175 && Rules.coarsePitch(diameter: 0.007) == nil)
        #expect(abs(Rules.stressArea(diameter: 0.008, pitch: 0.00125) - 36.6e-6) < 0.05e-6)
        let grade = try #require(Rules.grade("8.8"))
        #expect(grade.ultimate == 800e6 && grade.yield == 640e6 && Rules.grade("10.9")?.yield == 940e6 && Rules.grade("12.9")?.ultimate == 1220e6 && Rules.grade("5.6") == nil)
    }

    @Test func twentyFiveNewtonMetresDrawAnM8To18Kilonewtons() {
        // M_A = F (0.16 P + 0.58 d2 μ_G + D_Km/2 μ_K): μ 0.12 in the thread and under the head, bearing diameter 11 mm.
        let preload = Rules.preload(torque: 25, diameter: 0.008, pitch: 0.00125, threadFriction: 0.12, headFriction: 0.12, bearingDiameter: 0.011)
        #expect(abs(preload - 18_379) < 5, "\(preload)")
        #expect(abs(Rules.bearingDiameter(diameter: 0.008) - 0.011) < 1e-12, "a socket head's mean bearing circle is 1.375 d")
    }

    @Test func anM8ClassEightEightTakesEighteenAndAHalfKilonewtonsWithTheTwist() {
        // 0.9 R_p0.2 A_s over √(1 + 3 [1.5 (d2/ds)(P/(π d2) + 1.155 μ_G)]²): 18.6 kN, 21.1 kN were there no twist.
        let limit = Rules.assemblyLimit(diameter: 0.008, pitch: 0.00125, yield: 640e6, threadFriction: 0.12)
        #expect(abs(limit - 18_623) < 10, "\(limit)")
        #expect(abs(Rules.assemblyLimit(diameter: 0.008, pitch: 0.00125, yield: 640e6, threadFriction: 0) - 0.9 * 640e6 * Rules.stressArea(diameter: 0.008, pitch: 0.00125) / pow(1 + 3 * pow(1.5 * 7.188 / 6.827 * 0.00125 / (.pi * 0.007188), 2), 0.5)) < 1)
    }

    @Test func aRolledThreadEnduresLessTheThickerTheScrew() {
        #expect(abs(Rules.fatigueStrength(diameter: 0.008) - 54.19e6) < 0.01e6 && abs(Rules.fatigueStrength(diameter: 0.012) - 48.875e6) < 0.01e6)
    }

    @Test func eachWayOfTighteningScattersThePreloadByItsOwnFactor() {
        #expect(Rules.Method.torque.scatter == 1.6 && Rules.Method.angle.scatter == 1.3 && Rules.Method.impact.scatter == 3.0)
        // The joint loses what its interfaces settle: 8 µm over a resilience of 2e-6 mm/N is 4 kN.
        #expect(abs(Rules.embeddingLoss(settling: 8e-6, resilience: 2e-9) - 4000) < 1e-9)
    }
}
