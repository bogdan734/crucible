import Foundation
import Testing
import simd

@testable import CrucibleDrone

/// The cascade of loops flying the quadcopter of `MulticopterTests`: to a point, round to a heading, and held in a wind.
@Suite struct AutopilotTests {
    /// Flies `seconds` with the autopilot deciding every 4 ms and the body stepped every millisecond; tells the largest throttle,
    /// the least, the largest tilt and the largest speed across.
    @discardableResult private func fly(_ quad: inout Multicopter, _ pilot: inout Autopilot, _ seconds: Double, wind: SIMD3<Double> = SIMD3())
        -> (most: Double, least: Double, tilt: Double, across: Double)
    {
        var (throttles, most, least, tilt, across) = ([Double](), 0.0, 1.0, 0.0, 0.0)
        for step in 0..<Int((seconds * 1000).rounded()) {
            if step % 4 == 0 { throttles = pilot.throttles(for: quad, seconds: 0.004) }
            quad.step(0.001, throttles: throttles, wind: wind)
            (most, least) = (max(most, throttles.max() ?? 0), min(least, throttles.min() ?? 1))
            let up = quad.state.attitude.act(SIMD3(0, 0, 1))
            tilt = max(tilt, acos(min(up.z, 1)))
            across = max(across, simd_length(SIMD2(quad.state.velocity.x, quad.state.velocity.y)))
        }
        return (most, least, tilt, across)
    }

    @Test func itFliesToAPointAndStopsThere() throws {
        // From hovering at the origin to 2 m ahead and 1 m up: within 5 cm after two seconds, over the point by less than a
        // tenth, and at rest after eight, the throttles always between nought and one.
        var (quad, _) = try MulticopterTests.hovering()
        var pilot = Autopilot()
        pilot.target = [2, 0, 1]
        var farthest = 0.0
        for _ in 0..<30 {
            fly(&quad, &pilot, 0.1)
            farthest = max(farthest, quad.state.position.x)
        }
        #expect(simd_length(quad.state.position - [2, 0, 1]) < 0.05 && farthest < 2.2, "\(quad.state.position) \(farthest)")
        let flown = fly(&quad, &pilot, 5)
        #expect(simd_length(quad.state.position - [2, 0, 1]) < 0.01 && simd_length(quad.state.velocity) < 0.01, "\(quad.state.position) \(quad.state.velocity)")
        #expect(flown.most <= 1 && flown.least >= 0)
    }

    /// Which way the body faces, rad from the world's x anticlockwise seen from above.
    private func heading(_ quad: Multicopter) -> Double {
        let facing = quad.state.attitude.act(SIMD3(1, 0, 0))
        return atan2(facing.y, facing.x)
    }

    @Test func itFliesWhereItThinksItIs() throws {
        // Told it stands a metre further along x than it does, it holds the target where it thinks it is: a metre short of it.
        var (quad, _) = try MulticopterTests.hovering()
        var (pilot, throttles) = (Autopilot(), [Double]())
        for step in 0..<6000 {
            var seen = quad.state
            seen.position.x += 1
            if step % 4 == 0 { throttles = pilot.throttles(for: quad, seen: seen, seconds: 0.004) }
            quad.step(0.001, throttles: throttles)
        }
        #expect(simd_length(quad.state.position - [-1, 0, 0]) < 0.02, "\(quad.state.position)")
    }

    @Test func itTurnsToAHeadingWithoutMoving() throws {
        // A quarter turn anticlockwise: 65° of it after half a second, within 2° after four, the position held within 2 cm.
        var (quad, _) = try MulticopterTests.hovering()
        var pilot = Autopilot()
        pilot.heading = .pi / 2
        fly(&quad, &pilot, 0.5)
        #expect(abs(heading(quad) * 180 / .pi - 65.39) < 1, "\(heading(quad) * 180 / .pi)")
        fly(&quad, &pilot, 3.5)
        #expect(abs(heading(quad) - .pi / 2) < 2 * .pi / 180 && simd_length(quad.state.position) < 0.02, "\(heading(quad)) \(quad.state.position)")
        // From 179° to −179° it turns the short way, through 180°, whichever of its two quaternions the attitude is held as.
        for sign in [1.0, -1] {
            quad.state.attitude = simd_quatd(vector: sign * simd_quatd(angle: 179 * .pi / 180, axis: [0, 0, 1]).vector)
            pilot.heading = -179 * .pi / 180
            fly(&quad, &pilot, 1)
            #expect(abs(heading(quad) + 179 * .pi / 180) < 1 * .pi / 180, "\(sign): \(heading(quad) * 180 / .pi)")
        }
    }

    @Test func itHoldsItsPlaceInAWind() throws {
        // A steady wind of 3 m/s along y: it leans into the wind and, its integrators taking up the push, holds the point within
        // 5 cm after ten seconds.
        var (quad, _) = try MulticopterTests.hovering()
        var pilot = Autopilot()
        fly(&quad, &pilot, 10, wind: [0, 3, 0])
        let up = quad.state.attitude.act(SIMD3(0, 0, 1))
        #expect(simd_length(quad.state.position) < 0.05 && up.y < -0.01, "\(quad.state.position) \(up)")
    }

    @Test func itClimbsAndDescendsNoFasterThanAllowedAndStaysUpright() throws {
        // 10 m up: no faster than a tenth over the 2 m/s allowed.
        var (quad, _) = try MulticopterTests.hovering()
        var pilot = Autopilot()
        pilot.target = [0, 0, 10]
        var fastest = 0.0
        for _ in 0..<40 {
            fly(&quad, &pilot, 0.1)
            fastest = max(fastest, quad.state.velocity.z)
        }
        #expect(fastest > 1.8 && fastest < 2.2, "\(fastest)")
        // Climbing at 3 m/s and asked to go down: it eases off, but never pushes down and never turns over.
        var (rising, _) = try MulticopterTests.hovering()
        rising.state.velocity.z = 3
        var down = Autopilot()
        down.target = [0, 0, -10]
        let flown = fly(&rising, &down, 3)
        #expect(flown.tilt < 0.01 && flown.least > 0.05, "\(flown)")
    }

    @Test func aTiltedBodyAsksForTheThrustAlongItsAxis() throws {
        // Hovering but rolled 30°: what holds it up is the thrust's share along the vertical, so the autopilot asks for its
        // weight's share along its own axis, m g cos 30°, while it rights itself.
        var (quad, _) = try MulticopterTests.hovering()
        quad.state.attitude = simd_quatd(angle: 30 * .pi / 180, axis: [1, 0, 0])
        var pilot = Autopilot()
        let thrust = pilot.throttles(for: quad, seconds: 0.004).map { quad.settle(throttle: $0).thrust }.reduce(0, +)
        #expect(abs(thrust / (1.5 * 9.80665 * cos(30 * Double.pi / 180)) - 1) < 0.02, "\(thrust)")
    }

    @Test func farAwayItGoesNoFasterAndLeansNoFurtherThanAllowed() throws {
        // A point 100 m away: the speed across and the tilt overshoot the 5 m/s and the 0.6 rad allowed by less than a tenth.
        var (quad, _) = try MulticopterTests.hovering()
        var pilot = Autopilot()
        pilot.target = [100, 0, 0]
        let flown = fly(&quad, &pilot, 10)
        #expect(flown.across < 5.5 && flown.across > 4.7 && flown.tilt < 0.66, "\(flown)")
        #expect(abs(quad.state.position.z) < 0.3)
    }

    @Test func theMixerSharesThrustAndTorquesAmongTheRotors() throws {
        let (quad, throttle) = try MulticopterTests.hovering()
        let pilot = Autopilot(), weight = 1.5 * 9.80665
        // The weight alone: every rotor at the hover throttle.
        #expect(pilot.mix(quad, thrust: weight, torque: SIMD3()).allSatisfy { abs($0 - throttle) < 1e-6 })
        // A roll torque: the left rotors (y > 0) up, the right ones down, by the same thrust: 0.2 N·m over four arms of 0.159 m.
        let shares = pilot.mix(quad, thrust: weight, torque: [0.2, 0, 0]), arm = 0.225 / 2.squareRoot()
        #expect(shares[1] > throttle && shares[2] > throttle && shares[0] < throttle && shares[3] < throttle)
        let left = quad.settle(throttle: shares[1]).thrust, hover = weight / 4
        #expect(abs(left - hover - 0.2 * arm / (4 * arm * arm)) < 0.02, "\(left - hover)")
        // A pitch torque nose up (about y): the front rotors (x > 0) down, the rear ones up — the moment of a thrust ahead of the
        // centre is about −y.
        let pitched = pilot.mix(quad, thrust: weight, torque: [0, 0.2, 0])
        #expect(pitched[0] < throttle && pitched[2] < throttle && pitched[1] > throttle && pitched[3] > throttle)
        // A yaw torque anticlockwise: the clockwise pair faster, the anticlockwise one slower.
        let yawed = pilot.mix(quad, thrust: weight, torque: [0, 0, 0.05])
        #expect(yawed[2] > throttle && yawed[3] > throttle && yawed[0] < throttle && yawed[1] < throttle)
    }

    @Test func aThrustIsTurnedIntoTheThrottleThatSettlesAtIt() throws {
        // The inverse of the rotors' steady curve: the throttle for a thrust settles at that thrust.
        let (quad, _) = try MulticopterTests.hovering()
        for thrust in [1.0, 3.677, 6, 9] {
            let throttle = quad.throttle(forThrust: thrust)
            #expect(abs(quad.settle(throttle: throttle).thrust / thrust - 1) < 1e-3, "\(thrust): \(quad.settle(throttle: throttle).thrust)")
        }
        #expect(quad.throttle(forThrust: 0) < 0.01 && quad.throttle(forThrust: 1000) == 1)
        // The map read backwards: the speed for a thrust pushes that thrust.
        #expect(abs(quad.map.at(quad.map.speed(forThrust: 4)).thrust - 4) < 1e-9 && quad.map.speed(forThrust: -1) == 0)
    }
}
