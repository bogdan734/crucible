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

    @Test func aCantileverUnderItsOwnWeightSagsByQL4Over8EI() async throws {
        // 500 x 10 x 10 mm of steel held at x = 0 and nothing but its weight on it: q = rho g A, the tip sags by q L^4 / (8 E I).
        let steel = try material("steel")
        let study = CADStudy(material: steel, supports: [CADRegion(face: "left")], loads: [], gravity: SIMD3(0, 0, -9.80665), meshSize: 4)
        let stress = try await engine.stress(CADRecipe(features: [.box("beam", size: [500, 10, 10])]), study: study)
        let q = steel.density * 9.80665 * 1e-4
        let tip = q * pow(0.5, 4) / (8 * steel.youngs * pow(0.01, 4) / 12)
        #expect(abs(stress.maxDisplacement - tip) / tip < 0.03, "tip \(stress.maxDisplacement * 1000) mm against \(tip * 1000)")
        #expect(stress.displacement.z < 0 && abs(stress.displacementAt.x - 0.5) < 1e-6, "down at the free end: \(stress.displacement) at \(stress.displacementAt)")
        await engine.stop()
    }

    @Test func aLongCantileverBendsAsTheElasticaWhenItsDeflectionIsLarge() async throws {
        // 1000 x 10 x 10 mm of steel held at x = 0, the end pushed down by P with P L^2 / E I = 1: the elastica (Bisshopp and Drucker
        // 1945) puts the tip 0.3017 L down and 0.0566 L back, within 2 % and 10 % (the corner that moves most sits a few mm off the
        // section's centre as the end turns); the linear solve, L/3 down and back only by the end's turn, 0.5 rad times 5 mm.
        let steel = try material("steel")
        let push = steel.youngs * pow(0.01, 4) / 12
        var study = CADStudy(
            material: steel, supports: [CADRegion(face: "left")], loads: [CADLoad(region: CADRegion(face: "right"), force: [0, 0, -push])], meshSize: 4)
        let beam = CADRecipe(features: [.box("beam", size: [1000, 10, 10])])
        let straight = try await engine.stress(beam, study: study)
        #expect(abs(-straight.displacement.z / (1.0 / 3) - 1) < 0.02 && abs(straight.displacement.x) < 0.003, "\(straight.displacement)")
        study.largeDeflection = true
        let bent = try await engine.stress(beam, study: study)
        #expect(abs(-bent.displacement.z / 0.3017 - 1) < 0.02 && abs(-bent.displacement.x / 0.0566 - 1) < 0.1, "\(bent.displacement)")
        await engine.stop()
    }

    @Test func aBarHungFromItsTopStretchesByRhoGLSquaredOverTwoE() async throws {
        // 10 x 10 x 1000 mm hung from its top face: the bottom drops by rho g L^2 / (2 E).
        let steel = try material("steel")
        let study = CADStudy(material: steel, supports: [CADRegion(face: "top")], loads: [], gravity: SIMD3(0, 0, -9.80665), meshSize: 5)
        let stress = try await engine.stress(CADRecipe(features: [.box("bar", size: [10, 10, 1000])]), study: study)
        let drop = steel.density * 9.80665 / (2 * steel.youngs)
        #expect(abs(stress.maxDisplacement - drop) / drop < 0.02, "\(stress.maxDisplacement * 1e6) um against \(drop * 1e6)")
        // The drop is flat near the free end, rho g (L^2 - z^2) / (2 E): the node that moves most is low down, not always at the bottom.
        #expect(stress.displacementAt.z < 0.1 && stress.displacement.z < 0, "the lower end drops most: \(stress.displacement) at \(stress.displacementAt)")
        await engine.stop()
    }

    @Test func aBarPulledPastYieldStretchesAsItsHardeningSays() async throws {
        // 200 x 10 x 10 mm of steel, 235 MPa yield rising by 2100 MPa per unit of plastic strain, pulled by 30 kN: 300 MPa, so
        // 65 / 2100 of plastic strain on top of 300 / 210 000 of elastic strain all along it.
        let steel = try material("steel")
        let study = CADStudy(
            material: steel, supports: [CADRegion(face: "left")], loads: [CADLoad(region: CADRegion(face: "right"), force: [30000, 0, 0])],
            hardening: 2100e6, meshSize: 5)
        let stress = try await engine.stress(CADRecipe(features: [.box("bar", size: [200, 10, 10])]), study: study)
        let stretch = 0.2 * (300e6 / steel.youngs + 65.0 / 2100)
        #expect(abs(stress.maxDisplacement - stretch) / stretch < 0.03, "\(stress.maxDisplacement * 1000) mm against \(stretch * 1000)")
        #expect(stress.maxPlasticStrain > 65.0 / 2100 && stress.maxPlasticStrain < 1.3 * 65 / 2100, "\(stress.maxPlasticStrain)")
        await engine.stop()
    }

    @Test func aBarPulledPastItsYieldLoadGivesWayAtYieldTimesArea() async throws {
        // Without hardening a bar of 100 mm2 at 235 MPa carries 23.5 kN and no more: pulled by 25 kN it gives way at 94 % of it.
        let study = CADStudy(
            material: try material("steel"), supports: [CADRegion(face: "left")],
            loads: [CADLoad(region: CADRegion(face: "right"), force: [25000, 0, 0])], hardening: 0, meshSize: 5)
        do {
            _ = try await engine.stress(CADRecipe(features: [.box("bar", size: [200, 10, 10])]), study: study)
            Issue.record("a bar pulled past its yield load held")
        } catch CADError.collapsed(let carried) {
            #expect(abs(carried * 25000 - 23500) / 23500 < 0.02, "it gave way at \(carried * 25000) N")
        }
        await engine.stop()
    }

    @Test func aCantileverBelowItsCollapseLoadFlowsOnlyAtItsRoot() async throws {
        // 100 x 10 x 10 mm, its root yields at sigma b h^2 / (6 L) = 392 N and a beam's hinge forms at 1.5 times that: 500 N bends it
        // past the first, short of the second, so it flows at the root, a little, and still carries the load.
        let study = CADStudy(
            material: try material("steel"), supports: [CADRegion(face: "left")],
            loads: [CADLoad(region: CADRegion(face: "right"), force: [0, 0, -500])], hardening: 0, meshSize: 2.5)
        let stress = try await engine.stress(CADRecipe(features: [.box("beam", size: [100, 10, 10])]), study: study)
        let elastic = 500.0 * pow(0.1, 3) / (3 * 210e9 * pow(0.01, 4) / 12)
        #expect(stress.maxPlasticStrain > 0 && stress.plasticStrainAt.x < 0.01, "\(stress.maxPlasticStrain) at \(stress.plasticStrainAt)")
        #expect(stress.maxDisplacement > elastic, "it bends more than it would were it elastic: \(stress.maxDisplacement) against \(elastic)")
        await engine.stop()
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

    @Test func aSolveLeavesNoFolderOfFreeCADsBehind() async throws {
        // FreeCAD made a folder named fcfem_… of its own for the mesher and again for the solver of every solve, and removed none:
        // 27 000 of them, 62 GB, by 18.11.
        func folders() throws -> Set<String> {
            Set(try FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path).filter { $0.hasPrefix("fcfem_") })
        }
        let before = try folders()
        // Two in a row: the folder one solve worked in goes with it, and the next makes its own.
        for _ in 0..<2 { _ = try await pulled(CADRecipe(features: [.box("bar", size: [100, 10, 5])]), by: [5000, 0, 0]) }
        let left = try folders().subtracting(before)
        #expect(left.isEmpty, "left behind: \(left.sorted())")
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
        // Two elements from the clamp the bar carries what the pull says, however fine the mesh.
        #expect(abs(stress.maxVonMisesAway - 100e6) < 5e6, "away from the clamp: \(stress.maxVonMisesAway / 1e6) MPa")
        #expect(stress.vonMisesAwayAt.x > 2 * stress.meshSize / 1000, "at \(stress.vonMisesAwayAt)")
        let limit = try material("steel").yieldStrength
        #expect(abs(stress.safetyFactorAway - limit / stress.maxVonMisesAway) < 1e-9 && stress.safetyFactorAway > stress.safetyFactor)
        await engine.stop()
    }

    @Test func aBarWhoseEndIsMovedIsMovedExactlyAndStressedAsTheStretchImplies() async throws {
        // 100 x 10 x 5 mm held at one end, the other end moved 0.0476 mm along the bar (the stretch 5 kN gives), the move holding the
        // end's sides in. It goes exactly there, the sides not at all; the stress away from the clamp is above F / A = 100 MPa, the
        // grip at the end raising it (to 135 as uniaxial strain, E (1 - v) / ((1 + v)(1 - 2 v)) over E; the corners' peak depends on the mesh).
        let study = CADStudy(
            material: try material("steel"), supports: [CADRegion(face: "left")],
            loads: [CADLoad(region: CADRegion(face: "right"), displacement: [0.0476, 0, 0])])
        let stress = try await engine.stress(CADRecipe(features: [.box("bar", size: [100, 10, 5])]), study: study)
        #expect(abs(stress.maxDisplacement - 0.0476e-3) < 1e-8 && abs(stress.displacement.x - 0.0476e-3) < 1e-8, "\(stress.displacement)")
        #expect(abs(stress.displacement.y) < 1e-9 && abs(stress.displacement.z) < 1e-9, "the sides are held: \(stress.displacement)")
        #expect((100e6...160e6).contains(stress.maxVonMisesAway), "\(stress.maxVonMisesAway / 1e6) MPa")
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

    @Test func aPlateWithAHoleCarriesThreeTimesTheStressAtTheHole() async throws {
        // Kirsch: far from the ends the peak at the hole wall is Kt = 3 times the stress of the plate; for a hole a fifth of the width
        // Heywood's fit for a finite plate gives 3.135 (his 3.00 - 3.13 r + 3.66 r^2 - 1.53 r^3 on the net section, over 1 - r, r = 0.2).
        let plate = CADRecipe(features: [.box("plate", size: [100, 40, 4]), .cylinder("hole", radius: 4, height: 4, at: [50, 20, 0]), .cut("part", base: "plate", tool: "hole")])
        let stress = try await pulled(plate, by: [20e6 * 40e-3 * 4e-3, 0, 0])
        #expect((56.4e6...69.0e6).contains(stress.maxVonMises), "peak \(stress.maxVonMises / 1e6) MPa against 62.7 in a plate pulled with 20 MPa")
        let fromHoleAxis = hypot(stress.vonMisesAt.x - 0.05, stress.vonMisesAt.y - 0.02)
        #expect(abs(fromHoleAxis - 0.004) < 1e-4, "the peak is on the wall of the hole: \(stress.vonMisesAt)")
        #expect(stress.vonMisesFromSupport > 0.04, "and well away from the clamp: \(stress.vonMisesFromSupport * 1000) mm")
        #expect(stress.maxVonMisesAway == stress.maxVonMises && stress.vonMisesAwayAt == stress.vonMisesAt, "so the stress away from supports is the peak")
        await engine.stop()
    }

    @Test func aPressureIsTheSameForceSpreadOverTheFacePressingIntoIt() async throws {
        // 10 MPa on 100 mm^2 is 1 kN: a 100 mm bar shortens by F L / (E A) = 4.76 micrometres; a negative pressure pulls.
        let bar = CADRecipe(features: [.box("bar", size: [100, 10, 10])])
        let steel = try material("steel")
        func pressed(_ megapascals: Double) async throws -> CADStress {
            try await engine.stress(bar, study: CADStudy(material: steel, supports: [CADRegion(face: "left")], loads: [CADLoad(region: CADRegion(face: "right"), pressure: megapascals)]))
        }
        let shortened = 1000 * 0.1 / (210e9 * 100e-6)
        let pushed = try await pressed(10)
        #expect(abs(pushed.displacement.x + shortened) / shortened < 0.02, "\(pushed.displacement.x * 1e6) um against -\(shortened * 1e6)")
        let pulledBack = try await pressed(-10)
        #expect(abs(pulledBack.displacement.x - shortened) / shortened < 0.02, "\(pulledBack.displacement.x * 1e6) um against \(shortened * 1e6)")
        let sameForce = try await pulled(bar, by: [-1000, 0, 0])
        #expect(abs(sameForce.displacement.x - pushed.displacement.x) / shortened < 0.01, "a force of -1 kN moves it \(sameForce.displacement.x * 1e6) um, the pressure \(pushed.displacement.x * 1e6)")
        await engine.stop()
    }

    @Test func aHoleHoldsThePartByEveryFaceOfItsWall() async throws {
        // A lug 60 x 20 x 6 mm held by a bolt hole and pushed 100 N across its thickness. Cut in two steps the wall comes in two
        // faces; the lug must be as stiff as with one face, and stiffer than with a hole that holds only half the depth.
        let lug = CADFeature.box("plate", size: [60, 20, 6])
        let whole = CADRecipe(features: [lug, .cylinder("bore", radius: 4, height: 6, at: [10, 10, 0]), .cut("part", base: "plate", tool: "bore")])
        let halves = CADRecipe(features: [
            lug, .cylinder("lower", radius: 4, height: 3, at: [10, 10, 0]), .cut("half", base: "plate", tool: "lower"),
            .cylinder("upper", radius: 4, height: 3, at: [10, 10, 3]), .cut("part", base: "half", tool: "upper"),
        ])
        let blind = CADRecipe(features: [lug, .cylinder("bore", radius: 4, height: 3, at: [10, 10, 0]), .cut("part", base: "plate", tool: "bore")])
        let steel = try material("steel")
        let study = CADStudy(material: steel, supports: [CADRegion(axis: "z")], loads: [CADLoad(region: CADRegion(face: "right"), force: [0, 0, -100])])
        let one = try await engine.stress(whole, study: study).maxDisplacement
        let two = try await engine.stress(halves, study: study).maxDisplacement
        let half = try await engine.stress(blind, study: study).maxDisplacement
        #expect(abs(two - one) / one < 0.02, "two faces of wall: \(two * 1000) mm, one face: \(one * 1000) mm")
        #expect(half > 1.05 * one, "a hole held over half the depth gives \(half * 1000) mm, the whole depth \(one * 1000) mm")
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
