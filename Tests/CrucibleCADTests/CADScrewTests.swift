import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Screws tightened in an assembly by superposition: a slice of the shank cooled on the mesh, against the gates B1 to B3 of
/// `docs/research/2026-11-12-s10-life-note.md` §3.4. The suite waits for `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADScrewTests {
    private let engine = CADEngine()

    private func material(_ name: String) throws -> CADMaterial { try #require(CADMaterials.named(name)) }

    /// Steel a hundred times as stiff: plates that do not give, so that one dimension is the whole story.
    private let rigid = CADMaterial(name: "rigid", youngs: 210e11, poisson: 0.3, density: 7850, yieldStrength: 235e8)

    /// A shank of 8 mm and a sleeve of 16 by 9 mm, both 40 mm long, between two rigid plates 16 mm across: B2's joint.
    private func sleeveJoint() async throws -> [CADAssemblyPart] {
        let plate = try await engine.run(CADRecipe(features: [.cylinder("plate", radius: 8, height: 10)]))
        let shank = try await engine.run(CADRecipe(features: [.cylinder("shank", radius: 4, height: 40)]))
        let sleeve = try await engine.run(CADRecipe(features: [.cylinder("outer", radius: 8, height: 40), .cylinder("bore", radius: 4.5, height: 40), .cut("sleeve", base: "outer", tool: "bore")]))
        return [
            CADAssemblyPart(name: "lower", step: plate.step, pose: CADPose(position: [0, 0, -0.01])), CADAssemblyPart(name: "screw", step: shank.step),
            CADAssemblyPart(name: "sleeve", step: sleeve.step), CADAssemblyPart(name: "upper", step: plate.step, pose: CADPose(position: [0, 0, 0.04])),
        ]
    }

    /// The joint held at its foot, pulled apart at its top by `newtons`, its screw drawn to 10 kN at most (angle-controlled: 7.69 kN
    /// at least) with nothing settling.
    private func pulled(_ newtons: Double) throws -> CADAssemblyStudy {
        CADAssemblyStudy(
            materials: ["lower": rigid, "upper": rigid, "screw": try material("steel"), "sleeve": try material("steel")],
            supports: [CADPartRegion(part: "lower", region: CADRegion(face: "bottom"))],
            loads: [CADPartLoad(part: "upper", load: CADLoad(region: CADRegion(face: "top"), force: [0, 0, newtons]))], meshSize: 1.5,
            screws: [CADScrew(part: "screw", diameter: 0.008, preload: 10_000, method: .angle, settling: 0)])
    }

    private var shank: Double { .pi * 0.004 * 0.004 }
    private var sleeveArea: Double { .pi * (0.008 * 0.008 - 0.0045 * 0.0045) }

    @Test func aSleeveJointHasTheResilienceAndTheShareOfOneDimension() async throws {
        // B2: c = L/E (1/A_b + 1/A_p) = 5.18e-9 m/N, Φ = A_b/(A_b + A_p) = 0.268.
        let found = try await engine.stress(placing: try await sleeveJoint(), study: try pulled(5000))
        let screw = try #require(found.screws.first)
        let resilience = 0.04 / 210e9 * (1 / shank + 1 / sleeveArea), share = shank / (shank + sleeveArea)
        #expect(abs(screw.resilience - resilience) / resilience < 0.05, "\(screw.resilience) m/N against \(resilience)")
        #expect(abs(screw.loadForce / 5000 - share) / share < 0.05, "Φ \(screw.loadForce / 5000) against \(share)")
        #expect(abs(screw.preloadHigh - 10_000) < 1e-6 && abs(screw.preloadLow - 10_000 / 1.3) < 1e-6 && screw.settlingLoss == 0, "\(screw)")
        #expect(abs(screw.forceHigh - (10_000 + screw.loadForce)) < 1e-6, "\(screw)")
        await engine.stop()
    }

    @Test func aSleeveJointOpensWhenTheLoadTakesItsClampAway() async throws {
        // B3: the joint opens at F_A = F_V / (1 − Φ), 1.366 F_V: for 7.69 kN at least, near 10.5 kN.
        let parts = try await sleeveJoint()
        func sleeveJoints(_ newtons: Double) async throws -> [CADAssemblyStress.Joint] {
            try await engine.stress(placing: parts, study: try pulled(newtons)).joints.filter { $0.between.contains("sleeve") }
        }
        // A bonded face always pulls a little at its edges, so the joint opens when the force pressing it shut is gone, not when a node
        // first pulls: that force falls in a straight line with the load, and where it crosses zero is where the joint opens.
        let shut = try await sleeveJoints(9_500), open = try await sleeveJoints(11_500)
        let before = try #require(shut.first?.clampLow), after = try #require(open.first?.clampLow)
        #expect(shut.count == 2 && shut.allSatisfy { ($0.clampLow ?? 0) > 0 } && open.allSatisfy { ($0.clampLow ?? 0) < 0 }, "\(shut), \(open)")
        let opening = 9_500 + 2_000 * before / (before - after), wanted = 10_000 / 1.3 / (1 - shank / (shank + sleeveArea))
        #expect(abs(opening - wanted) / wanted < 0.05, "opens at \(opening) N against \(wanted)")
        #expect(open.allSatisfy { ($0.openingShareLow ?? 0) > 0.5 }, "open, most of the face pulls: \(open)")
        await engine.stop()
    }

    @Test func aScrewThroughTwoPlatesPressesThemTogetherWithItsPreload() async throws {
        // B1: the pressure over the plates' joint adds up to the preload.
        let plate = try await engine.run(CADRecipe(features: [.box("block", size: [40, 40, 10], at: [-20, -20, 0]), .cylinder("hole", radius: 4.5, height: 10), .cut("plate", base: "block", tool: "hole")]))
        let screw = try await engine.run(CADRecipe(features: [
            .cylinder("head", radius: 7, height: 5, at: [0, 0, -5]), .cylinder("shank", radius: 4, height: 20), .union("headed", base: "head", tool: "shank"),
            .cylinder("nut", radius: 7, height: 5, at: [0, 0, 20]), .union("screw", base: "headed", tool: "nut"),
        ]))
        let parts = [
            CADAssemblyPart(name: "lower", step: plate.step), CADAssemblyPart(name: "upper", step: plate.step, pose: CADPose(position: [0, 0, 0.01])),
            CADAssemblyPart(name: "screw", step: screw.step),
        ]
        let study = CADAssemblyStudy(
            materials: ["lower": try material("aluminium"), "upper": try material("aluminium"), "screw": try material("steel")],
            supports: [CADPartRegion(part: "lower", region: CADRegion(face: "bottom"))], loads: [], meshSize: 2,
            screws: [CADScrew(part: "screw", diameter: 0.008, torque: 25)])
        let found = try await engine.stress(placing: parts, study: study)
        let joint = try #require(found.joints.first { Set($0.between) == ["lower", "upper"] })
        let screwFound = try #require(found.screws.first)
        // 25 N·m at 0.12 is 18.4 kN at most; the settling of 8 µm over the joint's resilience comes off the least.
        let clamp = try #require(joint.clampHigh)
        #expect(abs(screwFound.preloadHigh - 18_379) < 5 && abs(clamp - screwFound.preloadHigh) / screwFound.preloadHigh < 0.02, "\(joint), \(screwFound)")
        #expect(screwFound.settlingLoss > 0 && abs(screwFound.preloadLow - (18_379 / 1.6 - screwFound.settlingLoss)) < 5, "\(screwFound)")
        #expect(abs(screwFound.assemblyLimit - 18_623) < 10 && screwFound.serviceSafety > 1, "class 8.8: \(screwFound)")
        await engine.stop()
    }
}
