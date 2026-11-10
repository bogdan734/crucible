import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Parts under load, solved by CalculiX on a mesh gmsh makes, both run by FreeCAD; the suite waits for `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADStressTests {
    private let engine = CADEngine()

    private func material(_ name: String) throws -> CADMaterial { try #require(CADMaterials.named(name)) }

    private func failure(_ work: () async throws -> Void) async -> String? {
        do {
            try await work()
            return nil
        } catch {
            return "\(error)"
        }
    }

    /// Fixed at x = 0 (the face that looks left), `force` newtons spread over the face at the far end.
    private func pulled(_ recipe: CADRecipe, by force: SIMD3<Double>, of name: String = "steel") async throws -> CADStress {
        let study = CADStudy(material: try material(name), supports: [CADRegion(face: "left")], loads: [CADLoad(region: CADRegion(face: "right"), force: [force.x, force.y, force.z])])
        return try await engine.stress(recipe, study: study)
    }

    @Test func aCantileverBendsAsEulerBernoulliSays() async throws {
        // 100 x 10 x 10 mm, 100 N down on the free end: tip F L^3 / (3 E I) = 0.1905 mm, stress at the root M c / I = 60 MPa.
        let stress = try await pulled(CADRecipe(features: [.box("beam", size: [100, 10, 10])]), by: [0, 0, -100])
        let tip = 100.0 * pow(0.1, 3) / (3 * 210e9 * (0.01 * pow(0.01, 3) / 12))
        #expect(abs(stress.maxDisplacement - tip) / tip < 0.03, "tip \(stress.maxDisplacement * 1000) mm against \(tip * 1000)")
        #expect(abs(stress.maxVonMises - 60e6) / 60e6 < 0.10, "root stress \(stress.maxVonMises / 1e6) MPa against 60")
        #expect(stress.displacement.z < 0 && abs(stress.displacement.x) < 0.1 * abs(stress.displacement.z), "down, and not sideways: \(stress.displacement)")
        #expect(abs(stress.displacementAt.x - 0.1) < 1e-6, "the most moved point is on the free end: \(stress.displacementAt)")
        #expect(stress.vonMisesAt.x < 0.01, "the largest stress is at the root: \(stress.vonMisesAt)")
        #expect(abs(stress.volume - 1e-5) < 1e-10 && abs(stress.mass - 0.0785) < 1e-6, "\(stress.volume) m3, \(stress.mass) kg")
        #expect(stress.elements > 1000 && stress.nodes > stress.elements, "a mesh of second-order tetrahedra: \(stress.elements) elements, \(stress.nodes) nodes")
        await engine.stop()
    }

    @Test func aBarInTensionStretchesByForceOverStiffnessAndCarriesForceOverArea() async throws {
        // 100 x 10 x 5 mm, 5 kN along it: stress F / A = 100 MPa, stretch F L / (E A) = 0.0476 mm.
        let stress = try await pulled(CADRecipe(features: [.box("bar", size: [100, 10, 5])]), by: [5000, 0, 0])
        let stretch = 5000 * 0.1 / (210e9 * 50e-6)
        #expect(abs(stress.maxDisplacement - stretch) / stretch < 0.02, "stretch \(stress.maxDisplacement * 1000) mm against \(stretch * 1000)")
        #expect(stress.displacement.x > 0, "the bar is pulled to +x: \(stress.displacement)")
        // The clamped face holds the sides in, so the largest stress is at its edges and above F / A (it grows as the mesh is made finer).
        #expect((100e6...150e6).contains(stress.maxVonMises), "F / A at least, and what the clamp adds: \(stress.maxVonMises / 1e6) MPa")
        #expect(stress.vonMisesFromSupport < 2 * stress.meshSize / 1000, "the peak sits at the clamp, \(stress.vonMisesFromSupport * 1000) mm from it")
        await engine.stop()
    }

    @Test func theSafetyFactorIsYieldOverTheLargestStressAndTheMaterialReachesTheSolver() async throws {
        let bar = CADRecipe(features: [.box("bar", size: [100, 10, 5])])
        let steel = try await pulled(bar, by: [5000, 0, 0])
        let aluminium = try await pulled(bar, by: [5000, 0, 0], of: "aluminium")
        #expect(steel.safetyFactor == (try material("steel")).yieldStrength / steel.maxVonMises)
        #expect(aluminium.safetyFactor == (try material("aluminium")).yieldStrength / aluminium.maxVonMises)
        let softer = aluminium.maxDisplacement / steel.maxDisplacement
        let wanted = (try material("steel")).youngs / (try material("aluminium")).youngs
        #expect(abs(softer - wanted) / wanted < 0.03, "aluminium stretches \(softer) times as far as steel, the moduli say \(wanted)")
        #expect(abs(aluminium.mass / steel.mass - 2700.0 / 7850.0) < 1e-3, "the density reaches the mass")
        await engine.stop()
    }

    @Test func aStudyWithoutASupportOrALoadIsRefusedBeforeTheSolverStarts() async throws {
        let bar = CADRecipe(features: [.box("bar", size: [100, 10, 5])])
        let steel = try material("steel")
        let push = CADLoad(region: CADRegion(face: "right"), force: [1, 0, 0])
        let noSupport = await failure { _ = try await engine.stress(bar, study: CADStudy(material: steel, supports: [], loads: [push])) }
        #expect(noSupport?.contains("support") == true, "\(noSupport ?? "nothing")")
        let noLoad = await failure { _ = try await engine.stress(bar, study: CADStudy(material: steel, supports: [CADRegion(face: "left")], loads: [])) }
        #expect(noLoad?.contains("load") == true, "\(noLoad ?? "nothing")")
    }

    @Test func aMeshThatWouldTakeMinutesIsRefusedWithTheSizeThatWouldNot() async throws {
        let beam = CADRecipe(features: [.box("beam", size: [100, 10, 10])])
        let study = CADStudy(material: try material("steel"), supports: [CADRegion(face: "left")], loads: [CADLoad(region: CADRegion(face: "right"), force: [0, 0, -1])], meshSize: 0.2)
        let message = await failure { _ = try await engine.stress(beam, study: study) }
        #expect(message?.contains("tetrahedra") == true && message?.contains("use a size of at least") == true, "\(message ?? "nothing")")
        await engine.stop()
    }

    @Test func aRegionThatMatchesNoFaceIsNamed() async throws {
        let rod = CADRecipe(features: [.cylinder("rod", radius: 5, height: 50)])
        let steel = try material("steel")
        let message = await failure {
            _ = try await engine.stress(rod, study: CADStudy(material: steel, supports: [CADRegion(face: "left")], loads: [CADLoad(region: CADRegion(face: "top"), force: [0, 0, -1])]))
        }
        #expect(message?.contains("support 1") == true && message?.contains("no flat face looking left") == true, "\(message ?? "nothing")")
        await engine.stop()
    }
}
