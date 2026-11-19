import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Parts that touch, pressed together on CalculiX's contact, against Hertz's closed form for a ball on a plate; the suite waits for
/// `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADContactTests {
    private let engine = CADEngine()
    private var steel: CADMaterial { CADMaterials.named("steel")! }

    @Test func aSteelBallOnASteelPlateMakesHertzsPatchAndPeak() async throws {
        // A hemisphere of radius R = 10 mm, its flat top held, touching a plate of 30 x 30 x 10 mm at its pole; the plate's underside moved
        // up 0.02 mm. Hertz's closed form for the force that comes out: the patch's radius a = (3 F R / 4 E*)^(1/3) and the peak pressure
        // 3 F / (2 pi a^2), with 1 / E* = 2 (1 - v^2) / E.
        let ball = try await engine.run(CADRecipe(features: [
            .sphere("ball", radius: 10, at: [0, 0, 10]), .box("lid", size: [30, 30, 10], at: [-15, -15, 10]), .cut("half", base: "ball", tool: "lid"),
        ]))
        let plate = try await engine.run(CADRecipe(features: [.box("plate", size: [30, 30, 10], at: [-15, -15, 0])]))
        let parts = [CADAssemblyPart(name: "ball", step: ball.step, pose: CADPose(position: [0, 0, 0.010])), CADAssemblyPart(name: "plate", step: plate.step)]
        let study = CADContactStudy(
            materials: ["ball": steel, "plate": steel], contacts: [CADContact(between: ["ball", "plate"])],
            supports: [CADPartRegion(part: "ball", region: CADRegion(face: "top"))],
            loads: [CADPartLoad(part: "plate", load: CADLoad(region: CADRegion(face: "bottom"), displacement: [0, 0, 0.02]))], meshSize: 2, fineSize: 0.2)
        let result = try await engine.contact(placing: parts, study: study)
        let found = try #require(result.contacts.first)
        let modulus = 210e9 / (2 * (1 - 0.3 * 0.3))
        let radius = pow(3 * found.normalForce * 0.010 / (4 * modulus), 1.0 / 3)
        let peak = 3 * found.normalForce / (2 * .pi * radius * radius)
        #expect(found.normalForce > 500 && found.normalForce < 5000, "\(found.normalForce) N")
        #expect(abs(found.radius / radius - 1) < 0.08, "patch \(found.radius * 1000) mm against Hertz's \(radius * 1000)")
        // The mean pressure over the patch is 2/3 of the peak. The largest nodal pressure is ragged, a few elements across the patch: it came
        // out 0.1 % under the peak here, and 15 % over it on second-order tetrahedra.
        #expect(abs(found.normalForce / found.area / (2.0 / 3 * peak) - 1) < 0.10, "mean \(found.normalForce / found.area / 1e6) MPa against Hertz's \(2.0 / 3 * peak / 1e6)")
        #expect(found.maxPressure > 0.95 * peak && found.maxPressure < 1.30 * peak, "peak \(found.maxPressure / 1e6) MPa against Hertz's \(peak / 1e6)")
        #expect(hypot(found.pressureAt.x, found.pressureAt.y) < 0.4e-3, "the peak is on the axis: \(found.pressureAt)")
        #expect(abs(found.shearForce) < 0.01 * found.normalForce, "no friction, no shear: \(found.shearForce) N")
        await engine.stop()
    }

    @Test func aSteelBallPressedByAForceMakesHertzsPatchAndApproach() async throws {
        // The ball and plate above, the plate's underside pushed up by 1400 N instead of moved: nothing holds the plate but the ball, so
        // its face is moved up until it bears that force. Hertz for 1400 N: the patch's radius a = (3 F R / 4 E*)^(1/3) = 0.450 mm and the
        // approach a² / R = 0.0202 mm (the parts' bulk adds a little).
        let ball = try await engine.run(CADRecipe(features: [
            .sphere("ball", radius: 10, at: [0, 0, 10]), .box("lid", size: [30, 30, 10], at: [-15, -15, 10]), .cut("half", base: "ball", tool: "lid"),
        ]))
        let plate = try await engine.run(CADRecipe(features: [.box("plate", size: [30, 30, 10], at: [-15, -15, 0])]))
        let parts = [CADAssemblyPart(name: "ball", step: ball.step, pose: CADPose(position: [0, 0, 0.010])), CADAssemblyPart(name: "plate", step: plate.step)]
        let study = CADContactStudy(
            materials: ["ball": steel, "plate": steel], contacts: [CADContact(between: ["ball", "plate"])],
            supports: [CADPartRegion(part: "ball", region: CADRegion(face: "top"))],
            loads: [CADPartLoad(part: "plate", load: CADLoad(region: CADRegion(face: "bottom"), force: [0, 0, 1400]))], meshSize: 2, fineSize: 0.2)
        let result = try await engine.contact(placing: parts, study: study)
        let found = try #require(result.contacts.first), pushed = try #require(result.pushed), travel = try #require(result.travel)
        let modulus = 210e9 / (2 * (1 - 0.3 * 0.3))
        let radius = pow(3 * 1400 * 0.010 / (4 * modulus), 1.0 / 3)
        #expect(abs(pushed.z / 1400 - 1) <= CADPress.tolerance && abs(found.normalForce / 1400 - 1) < 0.01, "\(pushed) on the face, \(found.normalForce) N in the contact")
        #expect(abs(found.radius / radius - 1) < 0.08, "patch \(found.radius * 1000) mm against Hertz's \(radius * 1000)")
        #expect(abs(travel.z / (radius * radius / 0.010) - 1) < 0.05 && abs(travel.x) + abs(travel.y) < 1e-12, "moved \(travel * 1000) mm")
        await engine.stop()
    }

    @Test func aBlockLyingOnAPlateBearsWhatPressesIt() async throws {
        // A steel block of 10 x 10 x 5 mm lying on a plate of 30 x 30 x 5 mm with no gap at all, its top moved down 0.002 mm. FreeCAD gives
        // a contact's surfaces the element faces lying on their faces, and there the faces of both parts lie on both: the force in the
        // contact came to 55 N against 4499 N on the moved face, over 132 mm2. Each keeping its own part's, the two agree over the 100 mm2
        // of the underside, as for the block a hundredth of a millimetre above the plate moved down that and 0.002 mm more.
        let block = try await engine.run(CADRecipe(features: [.box("block", size: [10, 10, 5], at: [-5, -5, 0])]))
        let plate = try await engine.run(CADRecipe(features: [.box("plate", size: [30, 30, 5], at: [-15, -15, 0])]))
        func pressed(above: Double) async throws -> CADContactResult {
            let parts = [CADAssemblyPart(name: "block", step: block.step, pose: CADPose(position: [0, 0, 0.005 + above / 1000])), CADAssemblyPart(name: "plate", step: plate.step)]
            let study = CADContactStudy(
                materials: ["block": steel, "plate": steel], contacts: [CADContact(between: ["block", "plate"])],
                supports: [CADPartRegion(part: "plate", region: CADRegion(face: "bottom"))],
                loads: [CADPartLoad(part: "block", load: CADLoad(region: CADRegion(face: "top"), displacement: [0, 0, -above - 0.002]))], meshSize: 1.5)
            return try await engine.contact(placing: parts, study: study)
        }
        let lying = try await pressed(above: 0), apart = try await pressed(above: 0.01)
        let found = try #require(lying.contacts.first), pushed = try #require(lying.pushed)
        #expect(abs(found.normalForce / -pushed.z - 1) < 1e-3, "\(found.normalForce) N in the contact, \(pushed) on the moved face")
        #expect(abs(found.area - 100e-6) < 1e-6 && found.clearance == 0, "\(found.area * 1e6) mm2 at \(found.clearance * 1000) mm")
        #expect(abs(found.normalForce / apart.contacts[0].normalForce - 1) < 0.03, "\(found.normalForce) N lying, \(apart.contacts[0].normalForce) N from above")
        await engine.stop()
    }

    @Test func aBlockMovedAlongAPlateSlidesWithTheFrictionTheCoefficientSays() async throws {
        // A steel block of 10 x 10 x 5 mm a hundredth of a millimetre above a plate of 30 x 30 x 5 mm, the plate held underneath; the
        // block's top moved down by that and 0.002 mm more, which presses it with some 8 kN, and 0.05 mm along, ten times as far as it
        // takes to shear the block: it slides. Coulomb: the shear is the coefficient times the pressing force; with none, no shear.
        let block = try await engine.run(CADRecipe(features: [.box("block", size: [10, 10, 5], at: [-5, -5, 0])]))
        let plate = try await engine.run(CADRecipe(features: [.box("plate", size: [30, 30, 5], at: [-15, -15, 0])]))
        let parts = [CADAssemblyPart(name: "block", step: block.step, pose: CADPose(position: [0, 0, 0.00501])), CADAssemblyPart(name: "plate", step: plate.step)]
        func slid(friction: Double?) async throws -> CADContactResult.Contact {
            let study = CADContactStudy(
                materials: ["block": steel, "plate": steel], contacts: [CADContact(between: ["block", "plate"], friction: friction)],
                supports: [CADPartRegion(part: "plate", region: CADRegion(face: "bottom"))],
                loads: [CADPartLoad(part: "block", load: CADLoad(region: CADRegion(face: "top"), displacement: [0.05, 0, -0.012]))], meshSize: 1.5)
            return try #require(try await engine.contact(placing: parts, study: study).contacts.first)
        }
        let rough = try await slid(friction: 0.3), smooth = try await slid(friction: nil)
        #expect(rough.normalForce > 2000 && rough.normalForce < 20000, "\(rough.normalForce) N")
        #expect(abs(rough.shearForce / rough.normalForce - 0.3) < 0.015, "shear \(rough.shearForce) N over \(rough.normalForce) N is \(rough.shearForce / rough.normalForce)")
        #expect(abs(rough.area - 100e-6) < 5e-6, "the whole underside bears: \(rough.area * 1e6) mm2")
        #expect(abs(smooth.shearForce) < 0.01 * smooth.normalForce, "no friction, no shear: \(smooth.shearForce) N of \(smooth.normalForce)")
        await engine.stop()
    }
}
