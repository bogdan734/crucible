import Foundation
import Testing

@testable import CrucibleCAD

/// The arithmetic of fatigue, against the hand numbers of `docs/research/2026-11-12-s10-life-note.md` §2.5; no FreeCAD.
@Suite struct CADFatigueRulesTests {
    private typealias Rules = CADFatigueRules

    @Test func theSurfaceFactorFallsWithARougherFinishAndAStrongerMetal() {
        #expect(abs(Rules.surface(.machined, ultimate: 520e6) - 0.860) < 0.001, "Shigley's check value")
        let s235 = Rules.Finish.allCases.map { Rules.surface($0, ultimate: 360e6) }
        for (found, wanted) in zip(s235, [0.958, 0.948, 0.843, 0.778]) {
            #expect(abs(found - wanted) < 0.001, "\(s235)")
        }
        #expect(Rules.surface(.ground, ultimate: 50e6) == 1, "never above 1")
    }

    @Test func aMeasuredRoughnessCostsAStrongSteelMore() {
        for (rz, wanted) in [(6.3, 0.955), (25.0, 0.922), (100.0, 0.888)] {
            #expect(abs(Rules.roughness(rz: rz, ultimate: 360e6, aluminium: false) - wanted) < 0.001, "Rz \(rz)")
        }
        #expect(abs(Rules.roughness(rz: 25, ultimate: 1000e6, aluminium: false) - 0.785) < 0.001)
        #expect(Rules.roughness(rz: 0.5, ultimate: 360e6, aluminium: false) == 1, "polished")
        #expect(Rules.roughness(rz: 25, ultimate: 310e6, aluminium: true) < 1, "aluminium has its own base")
    }

    @Test func sizeAndLoadingTakeTheWorseOfPullingAndBendingUnlessTold() {
        let bar: SIMD3<Double> = [100, 10, 10]
        #expect(Rules.sizeAndLoading(nil, sizes: bar) == 0.85, "pulled is worse than bent for a bar 10 mm across")
        #expect(Rules.sizeAndLoading(.axial, sizes: bar) == 0.85)
        #expect(abs(Rules.sizeAndLoading(.bending, sizes: bar) - 1.24 * (0.808 * 10.0).pow(-0.107)) < 1e-12)
        let block: SIMD3<Double> = [100, 100, 300]
        #expect(abs(Rules.sizeAndLoading(nil, sizes: block) - 1.51 * (80.8).pow(-0.157)) < 1e-12, "a large section bends worse")
        #expect(Rules.sizeAndLoading(.bending, sizes: [2, 2, 5]) == 1, "small parts get no credit")
    }

    @Test func reliabilityAndTheShareAtAThousandCyclesAreTheTables() {
        #expect(Rules.reliability(90) == 0.897 && Rules.reliability(99.9) == 0.753 && Rules.reliability(50) == 1 && Rules.reliability(80) == nil)
        #expect(Rules.lowCycleShare(ultimate: 360e6) == 0.9)
        #expect(abs(Rules.lowCycleShare(ultimate: 950e6) - 0.805) < 0.001, "Shigley's f for 138 kpsi")
    }

    @Test func basquinsLineRunsFromAThousandCyclesToTheEndurance() {
        // S235 machined, pulled, 90 %: S_e = 0.948 x 0.85 x 0.897 x 180 = 130.1 MPa.
        let endurance = Rules.surface(.machined, ultimate: 360e6) * 0.85 * 0.897 * 180e6
        #expect(abs(endurance - 130.1e6) < 0.1e6, "\(endurance / 1e6)")
        let line = Rules.line(ultimate: 360e6, endurance: endurance, enduranceCycles: 1e6)
        #expect(abs(line.a - 807.0e6) / 807.0e6 < 0.001 && abs(line.b + 0.1321) < 0.0005, "\(line)")
        #expect(abs(line.cycles(at: 200e6) - 3.855e4) / 3.855e4 < 0.01 && abs(line.cycles(at: 150e6) - 3.402e5) / 3.402e5 < 0.01)
        #expect(abs(line.strength(at: 1e3) - 324e6) < 1e3 && abs(line.strength(at: 1e6) - endurance) < 1e3, "through both ends")
    }

    @Test func goodmanTakesNoCreditForCompression() {
        #expect(abs(Rules.goodman(amplitude: 50e6, mean: 50e6, strength: 130.1e6, ultimate: 360e6) - 1.911) < 0.001)
        #expect(abs(Rules.goodman(amplitude: 50e6, mean: -50e6, strength: 130.1e6, ultimate: 360e6) - 2.602) < 0.001)
        #expect(abs(Rules.equivalentReversed(amplitude: 50e6, mean: 50e6, ultimate: 360e6) - 58.06e6) < 0.01e6)
        #expect(Rules.equivalentReversed(amplitude: 50e6, mean: 360e6, ultimate: 360e6) == .infinity, "a mean at the ultimate breaks it at once")
    }
}

extension Double {
    fileprivate func pow(_ power: Double) -> Double { Foundation.pow(self, power) }
}
