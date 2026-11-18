import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// How a strike ends by the energy method, on forces against the way that have a closed form: a linear spring, and Hertz's ball on a plate.
@Suite struct CADImpactTests {
    private let spring = 2e8  // N/m
    private let weight = 2.0  // kg
    private let speed = 3.0  // m/s
    // The spring stops 2 kg at 3 m/s (9 J) after v sqrt(m/k) = 0.3 mm with v sqrt(m k) = 60 kN, in pi sqrt(m/k) = 314.16 microseconds.

    /// The steps of a push of `travel` along `way`, `count` of them: `law` gives the force along the push at the way gone; `across` is a
    /// force at right angles that does no work.
    private func steps(
        count: Int, travel: Double, way: SIMD3<Double> = [0, 0, 1], across: SIMD3<Double> = .zero, area: (Double) -> Double = { _ in 0 }, law: (Double) -> Double
    ) -> [CADContactResult.Step] {
        (1...count).map { k in
            let fraction = Double(k) / Double(count)
            let force = law(fraction * travel)
            return CADContactResult.Step(fraction: fraction, pushed: force * way + across, area: area(fraction * travel), normalForce: force)
        }
    }

    @Test func aSpringStopsABodyAtTheClosedFormsApproachForceAndTime() throws {
        let strike = CADImpact(mass: weight, speed: speed)
        let result = try CADImpactResult(of: strike, travel: [0, 0, 0.5e-3], clearance: 0, steps: steps(count: 8, travel: 0.5e-3) { spring * $0 })
        #expect(abs(result.approach / 0.3e-3 - 1) < 1e-6, "approach \(result.approach * 1000) mm")
        #expect(abs(result.peakForce / 60e3 - 1) < 1e-6, "force \(result.peakForce) N")
        #expect(abs(result.duration / (Double.pi * (weight / spring).squareRoot()) - 1) < 1e-4, "duration \(result.duration * 1e6) us")
        #expect(abs(result.share - 0.6) < 1e-9)
    }

    @Test func aHertzContactStopsABallWhereHertzSays() throws {
        // A steel ball of radius R = 10 mm and 16.44 g at 2 m/s on a steel plate: Johnson's closed forms, Contact Mechanics 11.2, with
        // E* = E / (2 (1 - v^2)): the approach (15 m v^2 / 16 E* sqrt R)^(2/5), the force 4/3 E* sqrt R approach^(3/2), and the duration
        // 2 approach / v times the integral of 1 / sqrt(1 - x^(5/2)), 2/5 B(2/5, 1/2) = 1.4716.
        let modulus = 210e9 / (2 * (1 - 0.3 * 0.3)), radius = 0.010, mass = 0.01644, fast = 2.0
        let stiffness = 4.0 / 3 * modulus * radius.squareRoot()
        let approach = pow(15 * mass * fast * fast / (16 * modulus * radius.squareRoot()), 0.4)
        let force = stiffness * pow(approach, 1.5)
        let duration = 2 * approach / fast * 0.4 * tgamma(0.4) * tgamma(0.5) / tgamma(0.9)
        let result = try CADImpactResult(
            of: CADImpact(mass: mass, speed: fast), travel: [0, 0, 1.3 * approach], clearance: 0,
            steps: steps(count: 16, travel: 1.3 * approach, area: { .pi * radius * $0 }) { stiffness * pow($0, 1.5) })
        #expect(abs(result.approach / approach - 1) < 0.005, "approach \(result.approach * 1000) mm against \(approach * 1000)")
        #expect(abs(result.peakForce / force - 1) < 0.005, "force \(result.peakForce) N against \(force)")
        #expect(abs(result.duration / duration - 1) < 0.005, "duration \(result.duration * 1e6) us against \(duration * 1e6)")
        // The patch is a circle of the area pi R approach, and the mean pressure over it F / (pi a^2).
        #expect(abs(result.area / (.pi * radius * approach) - 1) < 0.01)
        #expect(abs(result.meanPressure / (force / (.pi * radius * approach)) - 1) < 0.01, "mean \(result.meanPressure / 1e6) MPa")
    }

    @Test func theWayTheFacesStoodApartIsFreeFlightNotApproach() throws {
        // The same spring, but the faces stood 0.2 mm apart: no force until then. The body stops 0.3 mm after the touch all the same, and
        // the time counts from the touch.
        let travel = 0.7e-3
        let result = try CADImpactResult(
            of: CADImpact(mass: weight, speed: speed), travel: [0, 0, travel], clearance: 0.2e-3, steps: steps(count: 7, travel: travel) { spring * max($0 - 0.2e-3, 0) })
        #expect(abs(result.approach / 0.3e-3 - 1) < 1e-6, "approach \(result.approach * 1000) mm")
        #expect(abs(result.peakForce / 60e3 - 1) < 1e-6)
        #expect(abs(result.duration / (Double.pi * (weight / spring).squareRoot()) - 1) < 1e-4)
        #expect(abs(result.share - 0.5 / 0.7) < 1e-9)
    }

    @Test func aClearanceBeyondTheStopIsAStrikeThatIsOverBeforeTheTouch() {
        // The spring stops the body 0.3 mm in; faces said to be 0.4 mm apart would not have touched.
        do {
            _ = try CADImpactResult(of: CADImpact(mass: weight, speed: speed), travel: [0, 0, 0.5e-3], clearance: 0.4e-3, steps: steps(count: 8, travel: 0.5e-3) { spring * $0 })
            Issue.record("a strike over before the touch gave an answer")
        } catch let error as CADError {
            #expect(error.description.contains("over before the parts touch"), "\(error.description)")
        } catch {
            Issue.record("\(error)")
        }
    }

    @Test func onlyTheForceAlongThePushDoesWork() throws {
        // A push along (3, 0, 4) with a side force that the face's constraint also feels: the work is the force along the push.
        let way = SIMD3<Double>(0.6, 0, 0.8)
        let result = try CADImpactResult(
            of: CADImpact(mass: weight, speed: speed), travel: 0.5e-3 * way, clearance: 0,
            steps: steps(count: 8, travel: 0.5e-3, way: way, across: [0, 5000, 0]) { spring * $0 })
        #expect(abs(result.approach / 0.3e-3 - 1) < 1e-6, "approach \(result.approach * 1000) mm")
        #expect(abs(result.peakForce / 60e3 - 1) < 1e-6)
    }

    @Test func aPushTooShortSaysHowLongIsEnough() throws {
        // 0.1 mm of the spring takes up 1 J of the 9: the force at its end, 20 kN, over the 8 J left puts the stop within 0.4 mm more.
        do {
            _ = try CADImpactResult(of: CADImpact(mass: weight, speed: speed), travel: [0, 0, 0.1e-3], clearance: 0, steps: steps(count: 4, travel: 0.1e-3) { spring * $0 })
            Issue.record("a push that does not stop the body gave an answer")
        } catch let error as CADError {
            let said = error.description
            #expect(said.contains("takes up only 1 J of the strike's 9 J"), "\(said)")
            #expect(said.contains("push by up to 0.5 mm"), "\(said)")
        }
        // And that is enough: it stops inside it.
        let result = try CADImpactResult(of: CADImpact(mass: weight, speed: speed), travel: [0, 0, 0.5e-3], clearance: 0, steps: steps(count: 4, travel: 0.5e-3) { spring * $0 })
        #expect(result.approach < 0.5e-3)
    }

    @Test func aStrikeNeedsAMassASpeedAndAPush() {
        #expect(CADImpact(mass: 1, speed: 2).problem() == nil)
        #expect(CADImpact(mass: 1, speed: 2).energy == 2)
        #expect(CADImpact(mass: 0, speed: 2).problem()?.contains("mass") == true)
        #expect(CADImpact(mass: .nan, speed: 2).problem()?.contains("mass") == true)
        #expect(CADImpact(mass: 1, speed: -2).problem()?.contains("speed") == true)
        #expect(CADImpact(mass: 1, speed: .infinity).problem()?.contains("speed") == true)
        #expect(throws: CADError.self) { try CADImpactResult(of: CADImpact(mass: 1, speed: 2), travel: .zero, clearance: 0, steps: steps(count: 2, travel: 1e-3) { $0 }) }
        #expect(throws: CADError.self) { try CADImpactResult(of: CADImpact(mass: 1, speed: 2), travel: [0, 0, 1e-3], clearance: 0, steps: []) }
    }
}
