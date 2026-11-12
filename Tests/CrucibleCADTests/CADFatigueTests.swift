import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A bar pulled and pushed over and over, solved by CalculiX on gmsh's mesh in FreeCAD, against the hand numbers of
/// `docs/research/2026-11-12-s10-life-note.md` §2.5. The suite waits for `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADFatigueTests {
    private let engine = CADEngine()
    private let bar = CADRecipe(features: [.box("bar", size: [100, 10, 10])])

    private func material(_ name: String) throws -> CADMaterial { try #require(CADMaterials.named(name)) }

    /// The bar held at x = 0 with forces along it on its far end: (newtons, steady).
    private func study(_ loads: [(Double, Bool)], of name: String = "steel") throws -> CADStudy {
        CADStudy(
            material: try material(name), supports: [CADRegion(face: "left")],
            loads: loads.map { CADLoad(region: CADRegion(face: "right"), force: [$0.0, 0, 0], steady: $0.1) }, meshSize: 2.5)
    }

    /// The stress of a node two element sizes from the clamp is up to 5 % above the bar's own (`CADStressTests`): the clamp keeps
    /// the end from narrowing, and the worst node of the cycle is one of those.
    private let near = 0.05

    /// S235 machined, pulled, 90 %: S_e = 0.948 x 0.85 x 0.897 x 180 = 130.1 MPa.
    private let endurance = CADFatigueRules.surface(.machined, ultimate: 360e6) * 0.85 * 0.897 * 180e6

    @Test func aBarPulledAndPushedHasTheMarginOfItsEndurance() async throws {
        // +-10 kN on 100 mm2: 100 MPa back and forth: 130.1 / 100.
        let found = try await engine.fatigue(bar, study: try study([(10_000, false)]), cycle: CADCycle(ratio: -1))
        #expect(abs(found.safety - endurance / 100e6) / (endurance / 100e6) < near, "\(found.safety)")
        #expect(abs(found.amplitude - 100e6) / 100e6 < near && found.mean == 0 && found.life == nil, "\(found)")
        #expect(abs(found.safety - endurance / found.amplitude) < 1e-9, "a reversed cycle is judged by its amplitude alone")
        #expect(abs(found.strength - endurance) < 1 && found.sizeAndLoading == 0.85 && found.reliability == 0.897, "\(found)")
        #expect(abs(found.yieldSafety - 235e6 / found.amplitude) < 1e-9, "235 MPa over the peak of the cycle: \(found.yieldSafety)")
        // Every factor as the cycle names it: Rz 25 µm (0.922), bent (1.24 x 8.08^-0.107), 99 % (0.814), 1e7 cycles past the
        // endurance's 1e6 (the limit itself), and 100 MPa left in the surface, all of it mean.
        let named = try await engine.fatigue(
            bar, study: try study([(10_000, false)]), cycle: CADCycle(ratio: -1, cycles: 1e7, roughness: 25, reliability: 99, loading: .bending, residual: 100e6))
        let bent = 1.24 * pow(0.808 * 10, -0.107)
        #expect(abs(named.surface - 0.922) < 0.001 && abs(named.sizeAndLoading - bent) < 1e-12 && named.reliability == 0.814, "\(named)")
        #expect(abs(named.strength - named.surface * bent * 0.814 * 180e6) < 1 && named.mean == 100e6, "\(named)")
        let goodman = CADFatigueRules.goodman(amplitude: named.amplitude, mean: named.mean, strength: named.strength, ultimate: 360e6)
        #expect(abs(named.safety - goodman) < 1e-9, "\(named)")
        await engine.stop()
    }

    @Test func aPulsatingPullAndASteadyPullUnderAReversedOneCountAlike() async throws {
        // 0 to 10 kN, and 5 kN steady with +-5 kN on it: 50 MPa on a mean of 50, 1 / (50/130.1 + 50/360) = 1.911.
        let wanted = 1 / (50e6 / endurance + 50e6 / 360e6)
        let pulsing = try await engine.fatigue(bar, study: try study([(10_000, false)]), cycle: CADCycle(ratio: 0))
        let steadied = try await engine.fatigue(bar, study: try study([(5000, true), (5000, false)]), cycle: CADCycle(ratio: -1))
        for found in [pulsing, steadied] {
            // The mean is the sum of the three normal stresses (Sines): by the clamp the sides pull too, 54 MPa at 5.3 mm from it.
            #expect(abs(found.safety - wanted) / wanted < near && found.mean >= 50e6 && found.mean < 1.1 * 50e6, "\(found)")
            let goodman = CADFatigueRules.goodman(amplitude: found.amplitude, mean: found.mean, strength: endurance, ultimate: 360e6)
            #expect(abs(found.safety - goodman) < 1e-9, "\(found)")
        }
        // The two ways to the same cycle give the same stresses, as far as two meshes of one bar agree.
        #expect(abs(pulsing.amplitude - steadied.amplitude) / pulsing.amplitude < 0.01, "\(pulsing) against \(steadied)")
        await engine.stop()
    }

    @Test func aSteadyPushEarnsNoCredit() async throws {
        // 5 kN pushing steadily with +-5 kN on it: the mean is a compression and counts as nothing, 130.1 / 50.
        let found = try await engine.fatigue(bar, study: try study([(-5000, true), (5000, false)]), cycle: CADCycle(ratio: -1))
        #expect(abs(found.safety - endurance / 50e6) / (endurance / 50e6) < near && found.mean == 0, "\(found)")
        #expect(abs(found.yieldSafety - 235e6 / (2 * found.amplitude)) / found.yieldSafety < near, "pushed by 10 kN at the worst: \(found)")
        await engine.stop()
    }

    @Test func steelPastItsEnduranceFailsAfterBasquinsCycles() async throws {
        // +-20 kN: 200 MPa back and forth against 130.1; Basquin's line gives 3.9e4 cycles.
        let found = try await engine.fatigue(bar, study: try study([(20_000, false)]), cycle: CADCycle(ratio: -1))
        let life = try #require(found.life)
        let line = CADFatigueRules.line(ultimate: 360e6, endurance: endurance, enduranceCycles: 1e6)
        #expect(abs(found.safety - endurance / 200e6) / (endurance / 200e6) < near, "\(found.safety)")
        #expect(abs(life - line.cycles(at: found.amplitude)) / life < 1e-9, "\(life) cycles on the line at \(found.amplitude)")
        // 5 % more stress is 0.16 fewer decades on a line of slope -0.132.
        #expect(abs(log10(life) - log10(3.855e4)) < 0.2, "\(life) cycles")
        await engine.stop()
    }

    @Test func aluminiumHasNoEnduranceLimitAndALifeEvenWhenItHolds() async throws {
        // 6061-T6, +-5 kN: 50 MPa against its 96.5 MPa at 5e8 cycles after Marin; past 5e8 its line goes on falling.
        let data = try #require(try material("aluminium").fatigue)
        let strength = CADFatigueRules.surface(.machined, ultimate: data.ultimate) * 0.85 * 0.897 * data.endurance
        let line = CADFatigueRules.line(ultimate: data.ultimate, endurance: strength, enduranceCycles: data.enduranceCycles)
        let found = try await engine.fatigue(bar, study: try study([(5000, false)], of: "aluminium"), cycle: CADCycle(ratio: -1))
        let life = try #require(found.life)
        #expect(found.safety > 1 && abs(found.amplitude - 50e6) / 50e6 < near && life > 5e8, "\(found.safety), \(life)")
        // A measured roughness counts against aluminium's own base of 133 MPa.
        let rough = try await engine.fatigue(bar, study: try study([(5000, false)], of: "aluminium"), cycle: CADCycle(ratio: -1, roughness: 25))
        #expect(rough.surface == CADFatigueRules.roughness(rz: 25, ultimate: data.ultimate, aluminium: true), "\(rough.surface)")
        #expect(abs(life - line.cycles(at: found.amplitude)) / life < 1e-9, "\(life) cycles on the line at \(found.amplitude)")
        await engine.stop()
    }

    @Test func aPlateWithAHoleIsJudgedByThePeakAtItsWall() async throws {
        // Gate F5 of the note: 20 MPa back and forth on the plate of `CADStressTests`, Kt = 3.135 (Heywood) at the wall of its hole, so
        // 62.7 MPa there; its section of 40 x 4 mm is pulled worse than bent, 0.85 as for the bar: S_e 130.1 / 62.7 = 2.075.
        let plate = CADRecipe(features: [.box("plate", size: [100, 40, 4]), .cylinder("hole", radius: 4, height: 4, at: [50, 20, 0]), .cut("part", base: "plate", tool: "hole")])
        let study = CADStudy(
            material: try material("steel"), supports: [CADRegion(face: "left")], loads: [CADLoad(region: CADRegion(face: "right"), force: [3200, 0, 0])])
        let found = try await engine.fatigue(plate, study: study, cycle: CADCycle(ratio: -1))
        #expect(abs(found.safety - endurance / 62.7e6) / (endurance / 62.7e6) < 0.1 && found.sizeAndLoading == 0.85, "\(found)")
        #expect(abs(hypot(found.at.x - 0.05, found.at.y - 0.02) - 0.004) < 1e-4, "at the wall of the hole: \(found.at)")
        await engine.stop()
    }

    @Test func aCycleOfAMaterialWithoutFatigueDataOrWithoutACyclingLoadIsRefused() async throws {
        await #expect(throws: CADError.failed("material ABS has no fatigue data: its endurance is not known here")) {
            try await engine.fatigue(bar, study: try study([(100, false)], of: "ABS"), cycle: CADCycle(ratio: -1))
        }
        await #expect(throws: CADError.failed("a cycle needs a load that comes and goes: every load is steady")) {
            try await engine.fatigue(bar, study: try study([(100, true)]), cycle: CADCycle(ratio: -1))
        }
        let flowing = CADStudy(
            material: try material("steel"), supports: [CADRegion(face: "left")], loads: [CADLoad(region: CADRegion(face: "right"), force: [100, 0, 0])],
            hardening: 0)
        await #expect(throws: CADError.failed("fatigue here is of a part that stays elastic: leave plastic out")) {
            try await engine.fatigue(bar, study: flowing, cycle: CADCycle(ratio: -1))
        }
        await engine.stop()
    }
}
