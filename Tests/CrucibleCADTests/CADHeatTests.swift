import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A part that heat runs through, solved by CalculiX on the mesh gmsh makes, both run by FreeCAD, against the textbook: conduction
/// along a bar, a fin losing heat to the air, heat let in through a face, heat made inside a slab, and the stress of a bar that is not
/// let grow. The suite waits for `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADHeatTests {
    private let engine = CADEngine()
    private let bar = CADRecipe(features: [.box("bar", size: [100, 10, 10])])
    private let room = 293.15

    private func steel() throws -> CADMaterial { try #require(CADMaterials.named("steel")) }
    private func conductivity() throws -> Double { try #require(try steel().conductivity) }

    private func held(_ face: String, _ kelvin: Double) -> CADHeldTemperature { CADHeldTemperature(region: CADRegion(face: face), kelvin: kelvin) }

    /// Every face of the bar held at `kelvin`.
    private func everywhere(_ kelvin: Double) -> [CADHeldTemperature] {
        ["left", "right", "front", "back", "top", "bottom"].map { held($0, kelvin) }
    }

    @Test func aBarBetweenTwoTemperaturesRunsStraightFromTheOneToTheOther() async throws {
        let study = CADHeatStudy(material: try steel(), held: [held("left", 373.15), held("right", room)], probes: [[0.05, 0.005, 0.005], [0.025, 0.005, 0.005]])
        let heat = try await engine.heat(bar, study: study)
        #expect(abs(heat.hottest - 373.15) < 1e-6 && abs(heat.coldest - room) < 1e-6, "\(heat.hottest) and \(heat.coldest) K")
        #expect(heat.hottestAt.x < 1e-9 && abs(heat.coldestAt.x - 0.1) < 1e-9, "\(heat.hottestAt) \(heat.coldestAt)")
        // The temperature falls by 800 K a metre; a probe reads the node nearest to it, so it is judged where that node stands.
        for probe in heat.probes {
            #expect(abs(probe.kelvin - (373.15 - 800 * probe.at.x)) < 0.1, "\(probe)")
        }
        #expect(abs(heat.probes[0].at.x - 0.05) < 0.002 && abs(heat.probes[1].at.x - 0.025) < 0.002, "the nodes stand near the probes: \(heat.probes)")
        #expect(heat.stress == nil && heat.probes.allSatisfy { $0.vonMises == nil }, "nothing holds the bar, so no stress is said")
        await engine.stop()
    }

    @Test func aFinLosesItsHeatToTheAirAsTheFinEquationSays() async throws {
        // 200 x 10 x 10 mm, its root held at 100 C, air of 20 C at 25 W/(m2 K) on its sides and its tip:
        // T(L) = Tair + (Troot - Tair) / (cosh mL + h / (m k) sinh mL), m = sqrt(h P / (k A)).
        let k = try conductivity(), h = 25.0, length = 0.2
        let m = (h * 0.04 / (k * 1e-4)).squareRoot()
        let tip = room + 80 / (cosh(m * length) + h / (m * k) * sinh(m * length))
        let study = CADHeatStudy(
            material: try steel(), held: [held("left", 373.15)], convection: [CADConvection(coefficient: h, ambient: room)], probes: [[0.2, 0.005, 0.005]])
        let heat = try await engine.heat(CADRecipe(features: [.box("fin", size: [200, 10, 10])]), study: study)
        #expect(abs(heat.probes[0].kelvin - tip) < 0.1, "tip \(heat.probes[0].kelvin) K against \(tip)")
        #expect(abs(heat.coldest - tip) < 0.2 && heat.coldestAt.x > 0.199, "the coldest is at the tip: \(heat.coldest) at \(heat.coldestAt)")
        await engine.stop()
    }

    @Test func heatLetInThroughAFaceCrossesTheBarAsFourierSays() async throws {
        // 4 W into the far end, the near end held at 20 C, the sides shut: the far end is Q L / (k A) warmer.
        let rise = 4 * 0.1 / (try conductivity() * 1e-4)
        let study = CADHeatStudy(material: try steel(), held: [held("left", room)], inflows: [CADHeatInflow(region: CADRegion(face: "right"), watts: 4)])
        let heat = try await engine.heat(bar, study: study)
        #expect(abs(heat.hottest - room - rise) / rise < 0.01, "\(heat.hottest - room) K against \(rise)")
        #expect(heat.hottestAt.x > 0.0999, "at the end the heat comes in: \(heat.hottestAt)")
        await engine.stop()
    }

    @Test func aSlabHeatedInsideIsWarmestInItsMiddleByQLSquaredOverEightK() async throws {
        // 10 mm thick and 100 x 100 wide, both wide faces held at 20 C, 2 kW made evenly inside: q''' L^2 / (8 k) above them in the middle.
        let rise = 2000 / 1e-4 * 0.01 * 0.01 / (8 * (try conductivity()))
        let study = CADHeatStudy(material: try steel(), held: [held("left", room), held("right", room)], power: 2000, probes: [[0.005, 0.05, 0.05]])
        let heat = try await engine.heat(CADRecipe(features: [.box("slab", size: [10, 100, 100])]), study: study)
        #expect(abs(heat.hottest - room - rise) / rise < 0.02, "\(heat.hottest - room) K against \(rise)")
        #expect(abs(heat.probes[0].kelvin - heat.hottest) < 0.05 * rise, "the middle is the warmest: \(heat.probes[0].kelvin) and \(heat.hottest)")
        await engine.stop()
    }

    @Test func twoSlabsHeatedInsideShareThePowerAndRiseByQLSquaredOverTwoK() async throws {
        // Two slabs 10 mm thick and 10 mm apart, each held at 20 C on its outer face only: 4 kW made evenly inside the part is 2 kW
        // in each slab, which is warmest on its inner face, q''' L^2 / (2 k) above the held one.
        let rise = 4000 / 2e-4 * 0.01 * 0.01 / (2 * (try conductivity()))
        let pair = CADRecipe(features: [.box("slab", size: [10, 100, 100]), .linearArray("pair", base: "slab", count: 2, step: [20, 0, 0])])
        let study = CADHeatStudy(material: try steel(), held: [held("left", room), held("right", room)], power: 4000)
        let heat = try await engine.heat(pair, study: study)
        #expect(abs(heat.hottest - room - rise) / rise < 0.02, "\(heat.hottest - room) K against \(rise)")
        #expect(abs(heat.hottestAt.x - 0.01) < 1e-9 || abs(heat.hottestAt.x - 0.02) < 1e-9, "on an inner face: \(heat.hottestAt)")
        await engine.stop()
    }

    @Test func aBarHeldAtBothEndsAndWarmedCarriesEAlphaDeltaT() async throws {
        let material = try steel()
        let expansion = try #require(material.expansion)
        let study = CADHeatStudy(
            material: material, held: everywhere(room + 100), supports: [CADRegion(face: "left"), CADRegion(face: "right")], probes: [[0.05, 0.005, 0.005]])
        let heat = try await engine.heat(bar, study: study)
        let wanted = material.youngs * expansion * 100
        let middle = try #require(heat.probes[0].vonMises)
        #expect(abs(middle - wanted) / wanted < 0.05, "\(middle / 1e6) MPa in the middle against \(wanted / 1e6)")
        let stress = try #require(heat.stress)
        #expect(stress.maxVonMises >= stress.maxVonMisesAway && stress.maxVonMisesAway >= middle, "the middle is away from the supports: \(stress)")
        #expect(abs(stress.safetyFactor - material.yieldStrength / stress.maxVonMises) < 1e-12)
        #expect(abs(stress.safetyFactorAway - material.yieldStrength / stress.maxVonMisesAway) < 1e-12 && stress.vonMisesFromSupport < 0.0025)
        await engine.stop()
    }

    @Test func aWarmCantileverGrowsAndSagsUnderItsOwnWeight() async throws {
        // 500 x 10 x 10 mm held at x = 0, warmed by 100 K all over and weighed down: it grows by alpha L dT and sags by rho g A L^4 / (8 E I).
        let material = try steel()
        let growth = try #require(material.expansion) * 0.5 * 100
        let sag = material.density * 9.80665 * 1e-4 * pow(0.5, 4) / (8 * material.youngs * pow(0.01, 4) / 12)
        let study = CADHeatStudy(
            material: material, held: everywhere(room + 100), supports: [CADRegion(face: "left")], gravity: SIMD3(0, 0, -9.80665), meshSize: 4)
        let stress = try #require(try await engine.heat(CADRecipe(features: [.box("beam", size: [500, 10, 10])]), study: study).stress)
        #expect(abs(stress.displacement.x - growth) / growth < 0.03, "\(stress.displacement.x * 1000) mm along against \(growth * 1000)")
        #expect(abs(-stress.displacement.z - sag) / sag < 0.03, "\(-stress.displacement.z * 1000) mm down against \(sag * 1000)")
        await engine.stop()
    }

    @Test func aClampedBarIsJudgedByItsYieldAtItsOwnTemperature() async throws {
        // Held at both ends and warmed to 120 C: E alpha dT = 252 MPa, and at 120 C steel keeps 0.978 of its yield (EN 1993-1-2):
        // a margin of 0.978 x 235 / 252 = 0.912 in the middle, and less where the clamps keep it from widening.
        let material = try steel()
        let study = CADHeatStudy(
            material: material, held: everywhere(room + 100), supports: [CADRegion(face: "left"), CADRegion(face: "right")], probes: [[0.05, 0.005, 0.005]])
        let heat = try await engine.heat(bar, study: study)
        let share = try #require(material.hot?.share(atKelvin: room + 100))
        let middle = try #require(heat.probes[0].vonMises)
        #expect(abs(share * material.yieldStrength / middle - 0.912) / 0.912 < 0.05, "\(share * material.yieldStrength / middle) in the middle")
        let least = try #require(heat.hotSafety)
        #expect(abs(least.share - share) < 1e-9 && abs(least.kelvin - (room + 100)) < 1e-6, "the whole bar is at 120 C: \(least)")
        #expect(abs(least.factor - least.share * material.yieldStrength / least.vonMises) < 1e-9 * least.factor, "\(least)")
        #expect(least.factor <= share * material.yieldStrength / middle && !heat.beyondHotTable, "the least margin: \(least)")
        await engine.stop()
    }

    @Test func aPartHotterThanItsTableReachesIsGivenNoMargin() async throws {
        // 6061-T6 at 600 C: its table ends at 550 C.
        let aluminium = try #require(CADMaterials.named("aluminium"))
        let study = CADHeatStudy(material: aluminium, held: everywhere(873.15), supports: [CADRegion(face: "left")])
        let heat = try await engine.heat(bar, study: study)
        #expect(heat.beyondHotTable && heat.hotSafety == nil, "\(String(describing: heat.hotSafety))")
        await engine.stop()
    }

    @Test func aBarHeldAtOneEndAndWarmedGrowsByAlphaLDeltaT() async throws {
        let material = try steel()
        let growth = try #require(material.expansion) * 0.1 * 100
        let study = CADHeatStudy(material: material, held: everywhere(room + 100), supports: [CADRegion(face: "left")])
        let stress = try #require(try await engine.heat(bar, study: study).stress)
        #expect(abs(stress.maxDisplacement - growth) / growth < 0.02, "\(stress.maxDisplacement * 1000) mm against \(growth * 1000)")
        #expect(stress.displacementAt.x > 0.0999, "the far end moves most: \(stress.displacementAt)")
        await engine.stop()
    }
}
