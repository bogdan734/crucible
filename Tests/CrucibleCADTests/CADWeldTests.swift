import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A weld between two parts of an assembly, judged by EN 1993-1-9 from the force CalculiX carries across it. The suite waits for
/// `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADWeldTests {
    private let engine = CADEngine()

    private func material(_ name: String) throws -> CADMaterial { try #require(CADMaterials.named(name)) }

    /// Two plates 50 x 20 x 10 mm butted end to end and welded across their 200 mm² ends.
    private func buttWeld() async throws -> [CADAssemblyPart] {
        let plate = try await engine.run(CADRecipe(features: [.box("plate", size: [50, 20, 10])]))
        return [CADAssemblyPart(name: "left", step: plate.step), CADAssemblyPart(name: "right", step: plate.step, pose: CADPose(position: [0.05, 0, 0]))]
    }

    private func study(_ loads: [CADPartLoad], ratio: Double = -1, steel: String = "steel") throws -> CADAssemblyStudy {
        CADAssemblyStudy(
            materials: ["left": try material(steel), "right": try material(steel)], supports: [CADPartRegion(part: "left", region: CADRegion(face: "left"))],
            loads: loads, meshSize: 2.5, welds: [CADWeld(between: ["left", "right"])], cycle: CADCycle(ratio: ratio))
    }

    private func pull(_ newtons: Double, steady: Bool = false) -> CADPartLoad {
        CADPartLoad(part: "right", load: CADLoad(region: CADRegion(face: "right"), force: [newtons, 0, 0], steady: steady))
    }

    @Test func aButtWeldPulledBackAndForthLastsWhatItsCategorySays() async throws {
        // ±10 kN on 200 mm²: 50 MPa each way, a range of 100 MPa; category 71 with γ = 1.15 gives 4.71e5 cycles.
        let found = try await engine.stress(placing: try await buttWeld(), study: try study([pull(10_000)]))
        let weld = try #require(found.welds.first)
        #expect(abs(weld.range - 100e6) / 100e6 < 0.01 && weld.shearRange < 1e6, "\(weld)")
        let life = try #require(weld.life)
        #expect(abs(life - 4.707e5) / 4.707e5 < 0.03 && weld.shearLife == nil && weld.combinedLife == life, "\(weld)")
        await engine.stop()
    }

    @Test func aSteadyLoadAddsNothingToTheRange() async throws {
        // 20 kN that stays and 10 kN that comes and goes, from nothing to full: the range is 50 MPa, whatever the mean.
        let found = try await engine.stress(placing: try await buttWeld(), study: try study([pull(20_000, steady: true), pull(10_000)], ratio: 0))
        let weld = try #require(found.welds.first)
        #expect(abs(weld.range - 50e6) / 50e6 < 0.01, "\(weld)")
        #expect(abs(try #require(weld.life) - 5e6 * pow(0.737 * 71 / (1.15 * 50), 5)) / 5e6 < 0.2, "under Δσ_D the slope is 5: \(weld)")
        await engine.stop()
    }

    @Test func aWeldThatIsNotOfSteelOrHasNoCycleIsRefused() async throws {
        let parts = try await buttWeld()
        await #expect(throws: CADError.failed("weld 1: left is of aluminium; EN 1993-1-9 judges welds in steel, and aluminium's EN 1999-1-3 is not in yet")) {
            try await engine.stress(placing: parts, study: try study([pull(1000)], steel: "aluminium"))
        }
        var cycleless = try study([pull(1000)])
        cycleless.cycle = nil
        await #expect(throws: CADError.failed("welded joints need a cycle: how the loads come and go")) { try await engine.stress(placing: parts, study: cycleless) }
        await engine.stop()
    }
}
