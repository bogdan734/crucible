import Foundation
import Testing
import simd

@testable import CrucibleDrone

/// A fixed-wing drone of 2 m span on an APC 10×4.7 and three cells, against the formulas of flight mechanics.
@Suite struct FixedWingTests {
    /// The wing, its battery of 3 Ah `drawn` Ah down.
    static func wing(drawn: Double = 1.5) throws -> FixedWing {
        let propeller = try Propeller(uiuc: "0.15 0.109 21.11\n0.50 0.223 17.06\n0.75 0.197 10.27\n1.00 0.042 5.04", diameter: 0.254, airfoil: .apcSlowFlyer)
        var battery = try Battery(cells: 3, capacity: 3, resistance: 0.03, curve: Battery.lithiumPolymer(capacity: 3), ratedCurrent: 3)
        battery.draw(drawn, for: 3600)
        let map = RotorMap(propeller, upTo: 12000, steps: 60, streams: [0, 5, 10, 15, 20, 25, 30])
        var wing = FixedWing(motor: Motor(kv: 920, resistance: 0.1, noLoadCurrent: 0.5), map: map, rotorInertia: 1e-4, battery: battery)
        wing.state.position.z = -50
        return wing
    }

    /// Flies `seconds` with the pilot deciding every 10 ms; tells the least height and the speeds flown.
    @discardableResult private func fly(_ wing: inout FixedWing, _ pilot: inout WingPilot, _ seconds: Double, wind: SIMD3<Double> = SIMD3())
        -> (lowest: Double, slowest: Double, fastest: Double)
    {
        var (controls, lowest, slowest, fastest) = (FixedWing.Controls(), 1e9, 1e9, 0.0)
        for step in 0..<Int((seconds * 1000).rounded()) {
            if step % 10 == 0 { controls = pilot.controls(for: wing, wind: wind, seconds: 0.01) }
            wing.step(0.001, controls: controls, wind: wind)
            let speed = simd_length(wing.state.velocity)
            (lowest, slowest, fastest) = (min(lowest, wing.state.height), min(slowest, speed), max(fastest, speed))
        }
        return (lowest, slowest, fastest)
    }

    @Test func theWingLiftsByHelmboldsSlope() {
        // 2 m over 0.45 m²: an aspect ratio of 8.9, and 2πA / (2 + √(A² + 4)) = 5.03 per radian; an endless wing's 2π and a
        // short one's πA/2 at the ends. Induced drag 1 / (π e A); pitch stiffness the slope times the static margin.
        var frame = Airframe()
        #expect(abs(frame.aspectRatio - 4 / 0.45) < 1e-12 && abs(frame.liftSlope - 5.0265) < 1e-4)
        #expect(abs(frame.inducedDrag - 1 / (.pi * 0.8 * 4 / 0.45)) < 1e-12 && abs(frame.pitchStiffness + 5.0265 * 0.12) < 1e-4)
        frame.span = 1000
        #expect(abs(frame.liftSlope / (2 * .pi) - 1) < 0.003)
        frame.span = 0.1
        #expect(abs(frame.liftSlope / (.pi * frame.aspectRatio / 2) - 1) < 0.001)
    }

    @Test func trimmedItFliesLevel() throws {
        // At 15 m/s: 2.5° of attack with the elevator nearly neutral and two thirds of the throttle; in that state the lift and
        // the weight balance, the pitch moment is nought, and a tenth of a second on nothing has changed but the place.
        var wing = try Self.wing()
        let trim = wing.trim(speed: 15)
        #expect(abs(trim.attack * 180 / .pi - 2.511) < 0.01 && abs(trim.controls.elevator) < 0.02 && trim.controls.throttle > 0.6 && trim.controls.throttle < 0.75, "\(trim)")
        wing.state = trim.state
        wing.state.position.z = -50
        let air = wing.air(wing.state, trim.controls)
        #expect(abs(air.attack - trim.attack) < 1e-9 && abs(air.moment.y) < 1e-6 && abs(air.sideslip) < 1e-12, "\(air)")
        let weightAcross = 2.5 * 9.80665 * cos(trim.attack)
        #expect(abs(-air.force.z - weightAcross) < 1e-6, "\(air.force)")
        for _ in 0..<100 { wing.step(0.001, controls: trim.controls) }
        #expect(abs(simd_length(wing.state.velocity) - 15) < 0.01 && simd_length(wing.state.rates) < 0.01 && abs(wing.state.height - 50) < 0.01, "\(wing.state)")
        // Too slow for its wing it cannot be trimmed: below √(2W / ρSC_Lmax), 8.3 m/s, the lift it needs is past its most.
        let stall = (2 * 2.5 * 9.80665 / (1.225 * 0.45 * 1.3)).squareRoot()
        #expect(abs(stall - 8.27) < 0.01)
        let slow = wing.trim(speed: 7)
        #expect(wing.airframe.liftSlope * (slow.attack - wing.airframe.noLift) + wing.airframe.elevatorLift * slow.controls.elevator > 1.3)
    }

    @Test func itTurnsToAHeadingHoldingItsHeightAndSpeed() throws {
        // A quarter turn to the east at 15 m/s and 50 m: within a degree after ten seconds, the height within 2.5 m and the speed
        // within a metre a second of what was asked all the while.
        var wing = try Self.wing()
        wing.state = wing.trim(speed: 15).state
        wing.state.position.z = -50
        var pilot = WingPilot(wing, speed: 15, height: 50)
        pilot.heading = .pi / 2
        let flown = fly(&wing, &pilot, 10)
        #expect(abs(wing.state.angles.heading - .pi / 2) < .pi / 180 && flown.lowest > 47.5 && flown.slowest > 14 && flown.fastest < 16, "\(wing.state.angles) \(flown)")
        // Ten seconds more and it is on the heading, the trim's aileron holding the propeller's torque off.
        fly(&wing, &pilot, 10)
        #expect(abs(wing.state.angles.heading - .pi / 2) < 0.1 * .pi / 180, "\(wing.state.angles.heading * 180 / .pi)")
        // From 170° to −170° it turns the short way, through south, and never back past north.
        pilot.heading = -170 * .pi / 180
        wing.state.attitude = simd_quatd(angle: 170 * .pi / 180, axis: [0, 0, 1]) * simd_quatd(angle: wing.state.angles.pitch, axis: [0, 1, 0])
        wing.state.velocity = wing.state.attitude.act(SIMD3(15, 0, 0))
        var nearest = Double.pi
        for _ in 0..<40 {
            fly(&wing, &pilot, 0.25)
            nearest = min(nearest, abs(wing.state.angles.heading))
        }
        #expect(nearest > 150 * .pi / 180 && abs(remainder(wing.state.angles.heading + 170 * .pi / 180, 2 * .pi)) < .pi / 180, "\(nearest * 180 / .pi)")
    }

    @Test func inAHeadWindItHoldsItsAirspeedAndGoesSlowerOverTheGround() throws {
        // Flying north at 15 m/s of airspeed against a wind of 5 m/s from the north: 10 m/s over the ground.
        var wing = try Self.wing()
        wing.state = wing.trim(speed: 15).state
        wing.state.position.z = -50
        var pilot = WingPilot(wing, speed: 15, height: 50)
        fly(&wing, &pilot, 20, wind: [-5, 0, 0])
        #expect(abs(wing.state.velocity.x - 10) < 0.3 && abs(wing.air(wing.state, FixedWing.Controls(), wind: [-5, 0, 0]).speed - 15) < 0.3, "\(wing.state.velocity)")
    }

    @Test func theAirsCoefficientsAreTheAirframes() throws {
        // At 20 m/s, 4° of attack and 3° of sideslip, turning at (0.5, 0.3, 0.2) rad/s with the elevator, the ailerons and the
        // rudder at 0.1, −0.05 and 0.08: each force and moment as the coefficients give it.
        var wing = try Self.wing()
        let (attack, sideslip) = (4 * Double.pi / 180, 3 * Double.pi / 180)
        wing.state.velocity = 20 * SIMD3(cos(attack) * cos(sideslip), sin(sideslip), sin(attack) * cos(sideslip))
        wing.state.rates = [0.5, 0.3, 0.2]
        let controls = FixedWing.Controls(elevator: 0.1, aileron: -0.05, rudder: 0.08, throttle: 0)
        let air = wing.air(wing.state, controls), a = wing.airframe, q = 0.5 * 1.225 * 400 * a.area
        let (p, pitchRate, r) = (0.5 * a.span / 40, 0.3 * a.chord / 40, 0.2 * a.span / 40)
        let lift = a.liftSlope * (attack - a.noLift) + a.pitchLift * pitchRate + a.elevatorLift * 0.1, drag = a.leastDrag + a.inducedDrag * lift * lift
        #expect(abs(air.attack - attack) < 1e-12 && abs(air.sideslip - sideslip) < 1e-12 && abs(air.lift - lift) < 1e-12 && abs(air.drag - drag) < 1e-12)
        #expect(abs(air.force.y - q * (a.sideslipSide * sideslip + a.rudderSide * 0.08)) < 1e-9)
        let roll = a.sideslipRoll * sideslip + a.rollDamping * p + a.yawRoll * r + a.aileronRoll * -0.05 + a.rudderRoll * 0.08
        let pitch = a.pitchMoment + a.pitchStiffness * attack + a.pitchDamping * pitchRate + a.elevatorPitch * 0.1
        let yaw = a.sideslipYaw * sideslip + a.rollYaw * p + a.yawDamping * r + a.rudderYaw * 0.08 + a.aileronYaw * -0.05
        #expect(abs(air.moment.x - q * a.span * roll) < 1e-9 && abs(air.moment.y - q * a.chord * pitch) < 1e-9 && abs(air.moment.z - q * a.span * yaw) < 1e-9, "\(air.moment)")
        // Past its most the lift is held there.
        wing.state.velocity = 20 * SIMD3(cos(0.4), 0, sin(0.4))
        #expect(wing.air(wing.state, FixedWing.Controls()).lift == 1.3)
        // The controls are held within ±0.4 rad and the throttle within nought and one.
        var (over, held) = (try Self.wing(), try Self.wing())
        over.state = over.trim(speed: 15).state
        held.state = over.state
        over.step(0.01, controls: FixedWing.Controls(elevator: 1, aileron: -1, rudder: 1, throttle: 2))
        held.step(0.01, controls: FixedWing.Controls(elevator: 0.4, aileron: -0.4, rudder: 0.4, throttle: 1))
        #expect(over.state == held.state)
    }

    @Test func askedForMoreSpeedItFliesIt() throws {
        // Flying 15 m/s and asked for 20, it trims itself again for 20, and twenty seconds on it flies 20 m/s within a tenth, its
        // height within a metre.
        var wing = try Self.wing()
        wing.state = wing.trim(speed: 15).state
        wing.state.position.z = -50
        var pilot = WingPilot(wing, speed: 15, height: 50)
        pilot.speed = 20
        fly(&wing, &pilot, 20)
        let speed = simd_length(wing.state.velocity)
        #expect(abs(speed - 20) < 0.1 && abs(wing.state.height - 50) < 1, "\(speed) \(wing.state.height)")
    }

    @Test func asTheBatteryRunsDownTheThrottlesIntegralKeepsTheSpeed() throws {
        // Trimmed on a battery a tenth drawn and flown on one nine tenths drawn, its voltage lower: the trim's throttle no longer
        // holds 15 m/s, and twenty seconds on the throttle's integral has taken up the rest.
        let fresh = try Self.wing(drawn: 0.3)
        var wing = try Self.wing(drawn: 2.7)
        wing.state = fresh.trim(speed: 15).state
        wing.state.position.z = -50
        var pilot = WingPilot(fresh, speed: 15, height: 50)
        fly(&wing, &pilot, 20)
        let speed = simd_length(wing.state.velocity)
        #expect(abs(speed - 15) < 0.1, "\(speed)")
    }

    @Test func tooFastToClimbItPitchesNoMoreThanAllowed() throws {
        // At 22 m/s asked for 15 and much more height, its pitch for the airspeed would be 0.7 rad over the trim's: it is held to
        // 0.3, the pitch loop overshooting that by less than two hundredths.
        var wing = try Self.wing()
        wing.state = wing.trim(speed: 22).state
        wing.state.position.z = -50
        var pilot = WingPilot(wing, speed: 15, height: 500)
        let trim = wing.trim(speed: 15).attack
        var highest = -1.0
        for _ in 0..<40 {
            fly(&wing, &pilot, 0.05)
            highest = max(highest, wing.state.angles.pitch)
        }
        #expect(highest > trim + 0.25 && highest < trim + 0.32, "\(highest - trim)")
        // Slowing to 15 it does not sink below it: an integral that had grown while the pitch was held would take it to 13.2 m/s.
        let after = fly(&wing, &pilot, 10)
        #expect(after.slowest > 14.5, "\(after)")
    }

    @Test func aSteadyTurnHasTheRadiusItsBankGives() throws {
        // Turning on and on at the bank allowed: its rate of turn is g tan φ / V, the radius V² / (g tan φ), within 5 %.
        var wing = try Self.wing()
        wing.state = wing.trim(speed: 15).state
        wing.state.position.z = -50
        var pilot = WingPilot(wing, speed: 15, height: 50)
        fly(&wing, &pilot, 2)
        let before = wing.state.angles.heading
        // Asked always for the heading a quarter turn ahead of where it is, it banks as far as allowed; the rate is taken over the
        // last five seconds of ten, the roll in long done.
        var turned = 0.0
        for round in 0..<40 {
            pilot.heading = wing.state.angles.heading + .pi / 2
            let start = wing.state.angles.heading
            fly(&wing, &pilot, 0.25)
            if round >= 20 { turned += remainder(wing.state.angles.heading - start, 2 * .pi) }
        }
        let late = wing.state.angles, speed = simd_length(wing.state.velocity)
        let wanted = 9.80665 * tan(late.roll) / speed
        let rate = turned / 5
        #expect(abs(rate / wanted - 1) < 0.05 && abs(late.roll - 0.6) < 0.05, "\(rate) \(wanted) \(late.roll) \(before)")
        // The turn's drag is more than level flight's, and the throttle's integral takes up what the trim did not give.
        #expect(abs(speed - 15) < 0.25, "\(speed)")
        // Coordinated: the rudder holds the sideslip within a degree and a half — the rest of a loop that only pulls in proportion;
        // a yaw damper in its place side-slips it by 6°.
        #expect(abs(wing.air(wing.state, FixedWing.Controls()).sideslip) < 1.5 * .pi / 180, "\(wing.air(wing.state, FixedWing.Controls()).sideslip * 180 / .pi)")
    }

    @Test func climbingItSpendsItsSpareThrustOnHeight() throws {
        // Asked for much more height, it climbs at full throttle and 15 m/s at the rate its spare power gives, (T − D) V / W,
        // within a tenth; asked then for much less, it glides down on no throttle at 15 m/s, sinking at the rate the same balance
        // gives with what the propeller then pushes. Its speed stays within a metre and a quarter a second of 15 as it goes into each.
        var wing = try Self.wing()
        wing.state = wing.trim(speed: 15).state
        wing.state.position.z = -50
        var pilot = WingPilot(wing, speed: 15, height: 500)
        for (asked, rising) in [(500.0, true), (-500.0, false)] {
            pilot.height = asked
            let flown = fly(&wing, &pilot, 10)
            #expect(flown.slowest > 13.75 && flown.fastest < 16.25, "\(asked) \(flown)")
            let (start, height) = (wing.state.time, wing.state.height)
            fly(&wing, &pilot, 5)
            let climb = (wing.state.height - height) / (wing.state.time - start)
            let air = wing.air(wing.state, FixedWing.Controls()), stream = wing.state.attitude.inverse.act(wing.state.velocity).x
            let thrust = wing.map.at(wing.state.rotor, stream: stream).thrust, speed = simd_length(wing.state.velocity)
            let drag = 0.5 * 1.225 * speed * speed * 0.45 * air.drag
            let wanted = (thrust - drag) * speed / (2.5 * 9.80665)
            #expect((rising ? climb > 1 : climb < -0.5) && abs(climb / wanted - 1) < 0.1 && abs(speed - 15) < 0.3, "\(asked) \(climb) \(wanted) \(speed)")
        }
    }
}
