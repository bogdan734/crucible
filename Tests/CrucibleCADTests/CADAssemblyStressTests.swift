import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Parts of an assembly solved as one, each of its own material, bonded where they touch; CalculiX on the meshes gmsh makes, both
/// run by FreeCAD. The suite waits for `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADAssemblyStressTests {
    private let engine = CADEngine()

    private func material(_ name: String) throws -> CADMaterial { try #require(CADMaterials.named(name)) }

    /// A block 10 x 10 x 20 mm of steel standing on the ground and one of aluminium on top of it.
    private func stack() async throws -> [CADAssemblyPart] {
        let block = try await engine.run(CADRecipe(features: [.box("block", size: [10, 10, 20])]))
        return [
            CADAssemblyPart(name: "lower", step: block.step), CADAssemblyPart(name: "upper", step: block.step, pose: CADPose(position: [0, 0, 0.02])),
        ]
    }

    /// The stack held at its foot and pressed down at its top by `newtons`; a pull for less than 0.
    private func pressed(_ newtons: Double) throws -> CADAssemblyStudy {
        CADAssemblyStudy(
            materials: ["lower": try material("steel"), "upper": try material("aluminium")], supports: [CADPartRegion(part: "lower", region: CADRegion(face: "bottom"))],
            loads: [CADPartLoad(part: "upper", load: CADLoad(region: CADRegion(face: "top"), force: [0, 0, -newtons]))], meshSize: 2.5)
    }

    /// How far the top of the stack moves under 10 kN: the two blocks in a row, F L / A (1 / Es + 1 / Ea).
    private func squeeze() throws -> Double {
        10_000 * 0.02 / 1e-4 * (1 / (try material("steel")).youngs + 1 / (try material("aluminium")).youngs)
    }

    @Test func blocksStackedAndPressedCarryTheLoadThroughTheirJoint() async throws {
        let found = try await engine.stress(placing: try await stack(), study: try pressed(10_000))
        let wanted = try squeeze()
        #expect(found.joints.count == 1 && found.joints[0].between == ["lower", "upper"], "one pair of faces touches: \(found.joints)")
        #expect(found.joints[0].openingShare < 0.01 && abs(found.joints[0].area - 1e-4) < 1e-9, "pressed shut: \(found.joints)")
        #expect(abs(found.maxDisplacement - wanted) / wanted < 0.03, "\(found.maxDisplacement * 1000) mm against \(wanted * 1000)")
        let upper = try #require(found.parts.first { $0.name == "upper" })
        #expect(abs(upper.safetyFactorAway - 276e6 / upper.maxVonMisesAway) < 1e-9 && abs(upper.mass - 0.0054) < 1e-6, "aluminium: \(upper)")
        await engine.stop()
    }

    @Test func blocksBondedCarryAPullAcrossTheJoint() async throws {
        // Both of steel, so that the joint does not squeeze one sideways against the other: 10 kN on 100 mm2 is 100 MPa in both,
        // and the top rises by F L / (E A) for the two together.
        var study = try pressed(-10_000)
        study.materials["upper"] = try material("steel")
        let found = try await engine.stress(placing: try await stack(), study: study)
        let wanted = 10_000 * 0.04 / (1e-4 * (try material("steel")).youngs)
        #expect(abs(found.maxDisplacement - wanted) / wanted < 0.03, "\(found.maxDisplacement * 1000) mm against \(wanted * 1000)")
        #expect(found.displacementAt.z > 0.0399 && found.displacement.z > 0, "the top moves up most: \(found.displacement) at \(found.displacementAt)")
        for part in found.parts {
            #expect(abs(part.maxVonMisesAway - 100e6) / 100e6 < 0.05, "\(part.name): \(part.maxVonMisesAway / 1e6) MPa at \(part.vonMisesAwayAt)")
        }
        // Pulled apart, the joint would open all over, by the 100 MPa that the bond carries.
        let joint = try #require(found.joints.first)
        #expect(joint.openingShare > 0.99 && abs(joint.maxTension - 100e6) / 100e6 < 0.1 && joint.frictionNeeded == nil, "\(joint)")
        await engine.stop()
    }

    @Test func aStackPressedAndPushedSidewaysNeedsTheFrictionOfThePushOverThePress() async throws {
        // Both of steel, 10 kN down and 200 N sideways on the top: the joint stays pressed (the bending is 24 MPa against the 100 of
        // the press) and slides unless its friction reaches 200 / 10 000.
        var study = try pressed(10_000)
        study.materials["upper"] = try material("steel")
        study.loads = [CADPartLoad(part: "upper", load: CADLoad(region: CADRegion(face: "top"), force: [200, 0, -10_000]))]
        let joint = try #require(try await engine.stress(placing: try await stack(), study: study).joints.first)
        #expect(joint.openingShare < 0.01, "\(joint)")
        let needed = try #require(joint.frictionNeeded)
        #expect(abs(needed - 0.02) / 0.02 < 0.25, "\(needed)")
        await engine.stop()
    }

    @Test func aPinBondedInABoreCarriesItsPullThroughTheBore() async throws {
        // A pin of 8 mm through the bore of a plate 10 mm thick, bonded there and pulled by 1 kN: above the plate it carries
        // F / A = 19.9 MPa.
        let plate = try await engine.run(
            CADRecipe(features: [
                .box("plate", size: [40, 20, 10]), .cylinder("bore", radius: 4, height: 10, at: [20, 10, 0]), .cut("part", base: "plate", tool: "bore"),
            ]))
        let pin = try await engine.run(CADRecipe(features: [.cylinder("pin", radius: 4, height: 30, at: [20, 10, -10])]))
        let study = CADAssemblyStudy(
            materials: ["plate": try material("steel"), "pin": try material("steel")], supports: [CADPartRegion(part: "plate", region: CADRegion(face: "bottom"))],
            loads: [CADPartLoad(part: "pin", load: CADLoad(region: CADRegion(face: "top"), force: [0, 0, 1000]))], meshSize: 1.5)
        let found = try await engine.stress(placing: [CADAssemblyPart(name: "plate", step: plate.step), CADAssemblyPart(name: "pin", step: pin.step)], study: study)
        #expect(found.joints.count == 1, "the pin's round face in the bore: \(found.joints)")
        let carried = try #require(found.parts.first { $0.name == "pin" })
        let wanted = 1000 / (Double.pi * 16e-6)
        #expect(abs(carried.maxVonMisesAway - wanted) / wanted < 0.05, "\(carried.maxVonMisesAway / 1e6) MPa at \(carried.vonMisesAwayAt) against \(wanted / 1e6)")
        await engine.stop()
    }

    @Test func aRegionOfAPartTheAssemblyDoesNotHaveIsNamed() async throws {
        var wrong = try pressed(1000)
        wrong.supports = [CADPartRegion(part: "middle", region: CADRegion(face: "bottom"))]
        do {
            _ = try await engine.stress(placing: try await stack(), study: wrong)
            Issue.record("a support on a part that is not there was taken")
        } catch CADError.failed(let message) {
            #expect(message.contains("middle") && message.contains("lower, upper"), "\(message)")
        }
        await engine.stop()
    }
}
