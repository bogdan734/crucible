import Testing

@testable import CrucibleCAD

/// Archard's wear and Rabinowicz's coefficients, the hand numbers of `docs/research/2026-11-12-s10-life-note.md` §4.
@Suite struct CADWearRulesTests {
    private typealias Rules = CADWearRules

    @Test func archardGivesTheGate() {
        // 100 N over 1 km on 120 HB (1177 MPa, HB being kgf/mm²) at K = 1e-4: 8.50 mm³.
        let hardness = Rules.hardness(brinell: 120)
        #expect(abs(hardness - 1176.798e6) < 1)
        #expect(abs(Rules.volume(coefficient: 1e-4, force: 100, distance: 1000, hardness: hardness) * 1e9 - 8.50) < 0.005)
    }

    @Test func theCoefficientFollowsLubricationAndPairing() {
        // Rabinowicz, ×10⁻⁶: dry 1500 / 500 / 100 / 15, poor 300 / 100 / 20 / 3, good 30 / 10 / 2 / 0.3, excellent 1 / 0.3 / 0.1 / 0.03.
        func k(_ lubrication: Rules.Lubrication, _ pairing: Rules.Pairing) -> Double { Rules.coefficient(lubrication, pairing) * 1e6 }
        #expect(abs(k(.dry, .identical) - 1500) < 1e-9 && abs(k(.dry, .incompatible) - 15) < 1e-9)
        #expect(abs(k(.poor, .compatible) - 100) < 1e-9 && abs(k(.poor, .partly) - 20) < 1e-9)
        #expect(abs(k(.good, .compatible) - 10) < 1e-9 && abs(k(.good, .incompatible) - 0.3) < 1e-9)
        #expect(abs(k(.excellent, .identical) - 1) < 1e-9 && abs(k(.excellent, .incompatible) - 0.03) < 1e-9)
    }

    @Test func theTableKnowsHowSomeMetalsPair() {
        #expect(Rules.pairing(.carbonSteel, .carbonSteel) == .identical && Rules.pairing(.stainlessSteel, .carbonSteel) == .identical)
        #expect(Rules.pairing(.carbonSteel, .aluminium) == .compatible && Rules.pairing(.titanium, .stainlessSteel) == .compatible)
        #expect(Rules.pairing(.aluminium, .aluminium) == .identical)
        #expect(Rules.pairing(.aluminium, .titanium) == nil && Rules.pairing(.abs, .carbonSteel) == nil)
    }

    @Test func eachMetalHasItsBrinellHardness() {
        #expect(Rules.brinell(.carbonSteel) == 120 && Rules.brinell(.stainlessSteel) == 123 && Rules.brinell(.aluminium) == 95)
        #expect(Rules.brinell(.titanium) == 334 && Rules.brinell(.abs) == nil)
    }
}
