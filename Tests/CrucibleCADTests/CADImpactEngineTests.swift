import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A strike read from CalculiX's contact solves, on a steel block that falls on a steel plate: flat faces, so the force against the way
/// is a straight line from the moment they touch; the suite waits for `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADImpactEngineTests {
    private let engine = CADEngine()
    private var steel: CADMaterial { CADMaterials.named("steel")! }

    private func fall(push: Double, steps: Int? = nil, gap: Double = 0.01) async throws -> (parts: [CADAssemblyPart], study: CADContactStudy) {
        // A block of 10 x 10 x 5 mm `gap` millimetres above a plate of 30 x 30 x 5 mm, the plate held underneath; the block's top is moved
        // down by `push`.
        let block = try await engine.run(CADRecipe(features: [.box("block", size: [10, 10, 5], at: [-5, -5, 0])]))
        let plate = try await engine.run(CADRecipe(features: [.box("plate", size: [30, 30, 5], at: [-15, -15, 0])]))
        let parts = [CADAssemblyPart(name: "block", step: block.step, pose: CADPose(position: [0, 0, (5 + gap) / 1000])), CADAssemblyPart(name: "plate", step: plate.step)]
        let study = CADContactStudy(
            materials: ["block": steel, "plate": steel], contacts: [CADContact(between: ["block", "plate"])],
            supports: [CADPartRegion(part: "plate", region: CADRegion(face: "bottom"))],
            loads: [CADPartLoad(part: "block", load: CADLoad(region: CADRegion(face: "top"), displacement: [0, 0, -push]))], meshSize: 2.5, increments: steps)
        return (parts, study)
    }

    @Test func aRiseInStepsReadsTheForceOnTheMovedFaceAtEach() async throws {
        let (parts, study) = try await fall(push: 0.05, steps: 5)
        let found = try await engine.contact(placing: parts, study: study)
        #expect(found.steps.count >= 5)
        #expect(abs(found.steps.last!.fraction - 1) < 1e-9)
        #expect(abs(found.contacts[0].clearance - 0.01e-3) < 1e-9, "clearance \(found.contacts[0].clearance * 1000) mm")
        // The first step moves the block 0.01 mm, which just closes the gap; the later ones press, and the force rises along a line.
        let pushed = found.steps.map { -$0.pushed.z }
        #expect(pushed.first! < 0.05 * pushed.last!, "no force before the faces meet: \(pushed)")
        #expect(zip(pushed, pushed.dropFirst()).allSatisfy { $0 <= $1 }, "the force only rises: \(pushed)")
        #expect(abs(pushed.last! / found.contacts[0].normalForce - 1) < 0.01, "the force on the moved face is the force in the contact")
        await engine.stop()
    }

    @Test func aBlockStoppedByAPlateStopsWhereTheStiffnessSays() async throws {
        // 0.5 kg at 2 m/s is 1 J. The block alone is a spring of E A / L = 4.2e9 N/m, and the plate and the contact only soften it, so it
        // stops at more than sqrt(2 E / k) = 0.022 mm with less than 92 kN; it is a straight line, so force and approach, and the
        // duration, go with the spring that they make.
        let (parts, study) = try await fall(push: 0.06)
        let strike = CADImpact(mass: 0.5, speed: 2)
        let result = try await engine.impact(strike, placing: parts, study: study)
        let stiffness = result.peakForce / result.approach
        #expect(stiffness > 0.8e9 && stiffness < 4.2e9, "stiffness \(stiffness / 1e9) MN/mm")
        #expect(result.approach > 0.022e-3 && result.approach < 0.05e-3, "approach \(result.approach * 1000) mm")
        // A force that rises faster than a line does less work than the spring of its end force, ½ F a; the plate and the contact stiffen a little.
        let spring = 0.5 * result.peakForce * result.approach / strike.energy
        #expect(spring > 0.85 && spring < 1.25, "½ F a is \(spring) of the strike's energy")
        #expect(abs(result.duration / (Double.pi * (0.5 / stiffness).squareRoot()) - 1) < 0.05, "duration \(result.duration * 1e6) us")
        #expect(result.area > 0.5 * 100e-6 && result.area <= 101e-6, "the whole underside bears: \(result.area * 1e6) mm2")
        await engine.stop()
    }

    @Test func theGapBeforeTheTouchIsFreeFlightNotApproach() async throws {
        // The same block 0.01 mm and 0.03 mm above the plate: it stops the same way into the plate after the touch, whatever it flew before.
        let near = try await fall(push: 0.08, gap: 0.01), far = try await fall(push: 0.08, gap: 0.03)
        let strike = CADImpact(mass: 0.5, speed: 2)
        let a = try await engine.impact(strike, placing: near.parts, study: near.study)
        let b = try await engine.impact(strike, placing: far.parts, study: far.study)
        #expect(abs(b.approach / a.approach - 1) < 0.05, "approach \(a.approach * 1000) mm and \(b.approach * 1000)")
        #expect(abs(b.peakForce / a.peakForce - 1) < 0.05, "force \(a.peakForce) N and \(b.peakForce)")
        #expect(b.share > a.share, "the far block uses more of the push: \(a.share) and \(b.share)")
        await engine.stop()
    }

    @Test func aSteelBallStrikingAPlateStopsWhereHertzSays() async throws {
        // The hemisphere of the contact test, radius R = 10 mm, which in steel is 16.44 g, at 2 m/s on a plate of 30 x 30 x 10 mm held
        // underneath; the plate's underside may go up 0.045 mm. Johnson's closed forms, Contact Mechanics 11.2, with E* = E / (2 (1 - v^2)):
        // the approach (15 m v^2 / 16 E* sqrt R)^(2/5) = 0.0310 mm, the force 4/3 E* sqrt R approach^(3/2) = 2.65 kN, and the duration
        // 2.943 approach / v = 45.6 us.
        let ball = try await engine.run(CADRecipe(features: [
            .sphere("ball", radius: 10, at: [0, 0, 10]), .box("lid", size: [30, 30, 10], at: [-15, -15, 10]), .cut("half", base: "ball", tool: "lid"),
        ]))
        let plate = try await engine.run(CADRecipe(features: [.box("plate", size: [30, 30, 10], at: [-15, -15, 0])]))
        let parts = [CADAssemblyPart(name: "ball", step: ball.step, pose: CADPose(position: [0, 0, 0.010])), CADAssemblyPart(name: "plate", step: plate.step)]
        let study = CADContactStudy(
            materials: ["ball": steel, "plate": steel], contacts: [CADContact(between: ["ball", "plate"])],
            supports: [CADPartRegion(part: "ball", region: CADRegion(face: "top"))],
            loads: [CADPartLoad(part: "plate", load: CADLoad(region: CADRegion(face: "bottom"), displacement: [0, 0, 0.045]))], meshSize: 2, fineSize: 0.2, increments: 9)
        let mass = steel.density * 2 * .pi / 3 * pow(0.010, 3), fast = 2.0
        let result = try await engine.impact(CADImpact(mass: mass, speed: fast), placing: parts, study: study)
        let modulus = 210e9 / (2 * (1 - 0.3 * 0.3)), radius = 0.010
        let approach = pow(15 * mass * fast * fast / (16 * modulus * radius.squareRoot()), 0.4)
        let force = 4.0 / 3 * modulus * radius.squareRoot() * pow(approach, 1.5)
        let duration = 2 * approach / fast * 0.4 * tgamma(0.4) * tgamma(0.5) / tgamma(0.9)
        #expect(abs(result.approach / approach - 1) < 0.05, "approach \(result.approach * 1000) mm against Hertz's \(approach * 1000)")
        #expect(abs(result.peakForce / force - 1) < 0.05, "force \(result.peakForce) N against Hertz's \(force)")
        #expect(abs(result.duration / duration - 1) < 0.05, "duration \(result.duration * 1e6) us against Hertz's \(duration * 1e6)")
        // Steel at 2.3 GPa over the patch flows (yield 0.2-0.4 GPa): the answer is the elastic one, and says what it takes to be elastic.
        #expect(result.meanPressure > 1.5e9, "mean pressure \(result.meanPressure / 1e6) MPa")
        await engine.stop()
    }

    @Test func aStudyWithTwoLoadsIsNotAStrike() async throws {
        var (parts, study) = try await fall(push: 0.05)
        study.loads.append(study.loads[0])
        await #expect(throws: CADError.self) { try await engine.impact(CADImpact(mass: 1, speed: 1), placing: parts, study: study) }
        await engine.stop()
    }
}
