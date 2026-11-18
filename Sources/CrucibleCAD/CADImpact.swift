import Foundation
import simd

/// A body that strikes a part: what it weighs and how fast it arrives.
public struct CADImpact: Equatable, Sendable {
    /// Kilograms.
    public var mass: Double
    /// Metres per second, as the body touches the part.
    public var speed: Double

    public init(mass: Double, speed: Double) {
        self.mass = mass
        self.speed = speed
    }

    /// Joules.
    public var energy: Double { 0.5 * mass * speed * speed }

    /// What is wrong with the impact before a solver sees it; nil when it can be tried.
    public func problem() -> String? {
        if !(mass > 0 && mass.isFinite) { return "the mass of the striking body must be a positive number of kg" }
        if !(speed > 0 && speed.isFinite) { return "the speed of the strike must be a positive number of m/s" }
        return nil
    }
}

/// How a strike ends by the energy method. The parts are pressed together in rising steps and the force on the face that moves is read at
/// each (`CADContactStudy.increments`): that is the force against the way. The body stops where the work of that force, ½ m v² for the
/// strike, is used up; the force there is the peak, and the time to the stop and back, with the speed at each point from the same work, is
/// how long the parts stay in contact. The parts' own inertia is left out, so the waves in them: the strike must last much longer than a wave
/// takes to cross a part (in steel some 5 mm a microsecond). Elastic only.
public struct CADImpactResult: Equatable, Sendable {
    /// Metres the moved face goes from the first touch of the parts to the stop.
    public var approach: Double
    /// Newtons.
    public var peakForce: Double
    /// Seconds from the first touch to the parts parting.
    public var duration: Double
    /// Of the first contact at the stop: square metres in contact, and the mean pressure over them in pascals.
    public var area: Double
    public var meanPressure: Double
    /// How much of the push the strike used, from 0 to 1: well below half and the steps are spread thin where it matters.
    public var share: Double

    /// `travel` is the vector the load moves the face by, metres; `clearance` is how far the faces stood apart before, metres: the nearest
    /// distance between them, which is the way the face goes before the touch when the push is along their normal.
    /// Throws when the push is too short to stop the body, saying how long is enough.
    public init(of impact: CADImpact, travel: SIMD3<Double>, clearance: Double, steps: [CADContactResult.Step]) throws {
        let length = simd_length(travel)
        guard length > 0, length.isFinite, !steps.isEmpty else { throw CADError.failed("a strike is read from a push of some length and the steps of its rise") }
        let way = travel / length
        // The force along the push against how far the face has gone, from rest, and the work done by the time it gets to each point.
        let moved = [0.0] + steps.map { $0.fraction * length }
        let force = [0.0] + steps.map { simd_dot($0.pushed, way) }
        var work = [0.0]
        for k in 1..<moved.count { work.append(work[k - 1] + 0.5 * (force[k - 1] + force[k]) * (moved[k] - moved[k - 1])) }
        let energy = impact.energy
        guard let end = work.firstIndex(where: { $0 >= energy }) else {
            let enough = length + (energy - work[work.count - 1]) / max(force[force.count - 1], .leastNormalMagnitude)
            throw CADError.failed(
                String(format: "a push of %.4g mm takes up only %.4g J of the strike's %.4g J: push by up to %.4g mm, which is enough", length * 1000, work[work.count - 1], energy, enough * 1000))
        }
        // Within a step the force is a straight line: f + s x at x from the step's start, and the work f x + s x^2 / 2.
        let start = end - 1
        let slope = (force[end] - force[start]) / (moved[end] - moved[start])
        let left = energy - work[start]
        let along = 2 * left / (force[start] + (force[start] * force[start] + 2 * slope * left).squareRoot())
        let stop = moved[start] + along
        peakForce = force[start] + slope * along
        guard stop > clearance else { throw CADError.failed("the strike is over before the parts touch") }
        approach = stop - clearance
        share = stop / length

        func worked(to point: Double) -> Double {
            let k = min(max(moved.firstIndex(where: { $0 >= point }) ?? moved.count - 1, 1), moved.count - 1)
            let x = point - moved[k - 1], s = (force[k] - force[k - 1]) / (moved[k] - moved[k - 1])
            return work[k - 1] + force[k - 1] * x + 0.5 * s * x * x
        }
        // The time from the touch to the stop is the sum of dx / v, with the speed v from the work: m v^2 / 2 = energy - work. v goes to
        // nothing at the stop, and x = stop - (stop - clearance) s^2 takes that out: dx = 2 (stop - clearance) s ds, v ~ s.
        let points = 400
        var half = 0.0
        for i in 0..<points {
            let s = (Double(i) + 0.5) / Double(points)
            let x = stop - approach * s * s
            let speed = (2 * max(energy - worked(to: x), .leastNormalMagnitude) / impact.mass).squareRoot()
            half += 2 * approach * s / speed / Double(points)
        }
        duration = 2 * half

        let fraction = stop / length
        func at(_ value: (CADContactResult.Step) -> Double) -> Double {
            let k = min(steps.firstIndex(where: { $0.fraction >= fraction }) ?? steps.count - 1, steps.count - 1)
            let before = k > 0 ? (steps[k - 1].fraction, value(steps[k - 1])) : (0.0, 0.0)
            let after = (steps[k].fraction, value(steps[k]))
            return before.1 + (after.1 - before.1) * (fraction - before.0) / (after.0 - before.0)
        }
        area = at(\.area)
        meanPressure = area > 0 ? at(\.normalForce) / area : 0
    }
}
