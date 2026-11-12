import Testing

@testable import CrucibleCAD

/// How far a joint that slides wears, from the force pressing it shut; no FreeCAD.
@Suite struct CADWearTests {
    private func material(_ name: String) -> CADMaterial {
        guard let found = CADMaterials.named(name) else { preconditionFailure("no \(name)") }
        return found
    }

    private var pair: [String: CADMaterial] { ["shaft": material("steel"), "bush": material("aluminium")] }

    @Test func aJointWearsADecadeAroundArchard() throws {
        // 1000 N on 100 mm², 10 mm a cycle for 1e6 cycles (10 km), oiled well, steel on aluminium (compatible, K = 1e-5), aluminium
        // the softer at 95 HB (931.6 MPa): 107.3 mm³, 1.073 mm deep, from a third of that to three times; 0.1 mm lasts 93 163 cycles.
        let wear = CADWear(between: ["shaft", "bush"], slide: 10e-3, cycles: 1e6, lubrication: .good, allowable: 0.1e-3)
        let worn = try #require(wear.worn(force: 1000...1000, area: 100e-6, materials: pair))
        #expect(worn.softer == "bush" && worn.brinell == 95 && worn.pairing == .compatible && abs(worn.coefficient - 1e-5) < 1e-15)
        #expect(abs(worn.volume.lowerBound * 1e9 - 107.34 / 3) < 0.01 && abs(worn.volume.upperBound * 1e9 - 107.34 * 3) < 0.05, "\(worn.volume)")
        #expect(abs(worn.depth.lowerBound * 1e3 - 1.0734 / 3) < 1e-4 && abs(worn.depth.upperBound * 1e3 - 1.0734 * 3) < 1e-3, "\(worn.depth)")
        let lasting = try #require(worn.cyclesToAllowable)
        #expect(abs(lasting.lowerBound - 93_163 / 3) < 1 && abs(lasting.upperBound - 93_163 * 3) < 3, "\(lasting)")
    }

    @Test func theForceRangeOfScrewsSpreadsTheRange() throws {
        // At 500 to 1000 N the least wear is a third of K at 500 N, the most three times K at 1000 N.
        let wear = CADWear(between: ["shaft", "bush"], slide: 10e-3, cycles: 1e6, lubrication: .good)
        let worn = try #require(wear.worn(force: 500...1000, area: 100e-6, materials: pair))
        #expect(abs(worn.volume.lowerBound * 1e9 - 107.34 / 6) < 0.01 && abs(worn.volume.upperBound * 1e9 - 107.34 * 3) < 0.05)
        #expect(worn.cyclesToAllowable == nil)
        // Nothing pressing it shut: no wear by sliding.
        #expect(wear.worn(force: 0...0, area: 100e-6, materials: pair) == nil)
    }

    @Test func whatTheRulesCannotCountIsNamedBeforeAnySolve() {
        let parts = ["shaft", "bush", "cover"]
        let wear = CADWear(between: ["shaft", "bush"], slide: 10e-3, cycles: 1e6, lubrication: .dry)
        #expect(wear.problem(materials: pair, parts: parts) == nil)
        #expect(CADWear(between: ["shaft", "lid"], slide: 1e-3, cycles: 1, lubrication: .dry).problem(materials: pair, parts: parts)?.hasPrefix("between must name two parts") == true)
        let plastic = ["shaft": material("steel"), "bush": material("ABS")]
        #expect(wear.problem(materials: plastic, parts: parts)?.contains("PV limit") == true)
        let own = ["shaft": material("steel"), "bush": CADMaterial(name: "bronze", youngs: 110e9, poisson: 0.34, density: 8800, yieldStrength: 200e6)]
        #expect(wear.problem(materials: own, parts: parts) == "bronze has no hardness here: wear needs the Brinell hardness of both parts")
        let light = ["shaft": material("titanium"), "bush": material("aluminium")]
        #expect(wear.problem(materials: light, parts: parts)?.hasPrefix("how titanium and aluminium pair is not in the table") == true)
        var paired = wear
        paired.pairing = .partly
        #expect(paired.problem(materials: light, parts: parts) == nil)
        #expect(CADWear(between: ["shaft", "bush"], slide: 0, cycles: 1, lubrication: .dry).problem(materials: pair, parts: parts)?.contains("slidePerCycleMm") == true)
        #expect(CADWear(between: ["shaft", "bush"], slide: 1e-3, cycles: 0, lubrication: .dry).problem(materials: pair, parts: parts)?.contains("cycles") == true)
    }
}
