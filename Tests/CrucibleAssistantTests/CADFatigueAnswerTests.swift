import Foundation
import Testing

@testable import CrucibleAssistant
@testable import CrucibleCAD

/// The words of a fatigue answer for each way a cycle can end, and what the count says it assumes; no FreeCAD.
@MainActor @Suite struct CADFatigueAnswerTests {
    private let steel = CADFatigueData(ultimate: 360e6, endurance: 180e6, enduranceCycles: 1e6, limit: true, aluminium: false, source: "S")

    private func found(life: Double?, safety: Double = 1.5, yieldSafety: Double = 2) -> CADFatigue {
        CADFatigue(
            safety: safety, at: .zero, amplitude: 100e6, mean: 0, strength: 130e6, surface: 0.948, sizeAndLoading: 0.85, reliability: 0.897,
            yieldSafety: yieldSafety, life: life, nodes: 1, elements: 1, meshSize: 2.5, seconds: 1)
    }

    private func verdict(_ found: CADFatigue, _ cycle: CADCycle = CADCycle(ratio: -1), data: CADFatigueData? = nil) -> String {
        ToolBox.fatigueAnswer(found, cycle: cycle, data: data ?? steel)["verdict"]?.string ?? ""
    }

    @Test func eachWayACycleEndsIsSaidInWords() {
        #expect(verdict(found(life: nil)) == "lasts for ever: the cycle stays under the endurance limit; Goodman margin 1.5 against it")
        #expect(verdict(found(life: 500, safety: 0.3)).hasPrefix("fails within a thousand cycles"))
        let million = CADCycle(ratio: -1, cycles: 1e6)
        #expect(
            verdict(found(life: 2e6), million)
                == "lasts the 1e+06 cycles asked and fails after about 2e+06; Goodman margin 1.5 against the fatigue strength at 1e+06 cycles")
        #expect(
            verdict(found(life: 5e5, safety: 0.9), million)
                == "fails after about 5e+05 cycles, before the 1e+06 asked; Goodman margin 0.9 against the fatigue strength at 1e+06 cycles")
        #expect(verdict(found(life: 5e5, safety: 0.9)) == "fails after about 5e+05 cycles: the cycle is above the endurance limit; Goodman margin 0.9 against it")
        let aluminium = CADFatigueData(ultimate: 310e6, endurance: 96.5e6, enduranceCycles: 5e8, limit: false, aluminium: true, source: "A")
        #expect(
            verdict(found(life: 2e9), data: aluminium)
                == "fails after about 2e+09 cycles: the material has no endurance limit and every cycle wears it; Goodman margin 1.5 against the fatigue strength at 5e+08 cycles")
        #expect(
            verdict(found(life: 5e4, yieldSafety: 0.8)).hasSuffix(
                "; the largest stress of the cycle passes the yield strength, so the first cycles bend it for good and this count, made for stresses under the yield, says too little"))
        #expect(!verdict(found(life: 5e4, yieldSafety: 1)).contains("yield"))
    }

    @Test func theNumbersAndWhatTheCountAssumesComeWithIt() {
        let answer = ToolBox.fatigueAnswer(
            found(life: nil), cycle: CADCycle(ratio: 0, roughness: 6.3, reliability: 99, loading: .bending, residual: -200e6), data: steel)
        #expect(answer["lifeCycles"] == nil && answer["amplitudeMPa"]?.number == 100 && answer["strengthMPa"]?.number == 130 && answer["source"]?.string == "S")
        #expect(abs((answer["factors"]?["surface"]?.number ?? 0) - 0.948) < 1e-9 && answer["firstCycleYieldSafety"]?.number == 2, "\(answer)")
        let assumptions = answer["assumptions"]?.string ?? ""
        for said in ["between 0 times themselves", "Rz 6.3 µm", "bending loading", "99 % of parts", "notch", "-200 MPa at the surface"] {
            #expect(assumptions.contains(said), "\(said) in \(assumptions)")
        }
        let plain = ToolBox.fatigueAnswer(found(life: 3e4), cycle: CADCycle(ratio: -1), data: steel)
        let words = plain["assumptions"]?.string ?? ""
        #expect(plain["lifeCycles"]?.number == 3e4 && words.contains("a machined surface") && words.contains("whichever counts worse") && !words.contains("residual"))
    }
}
