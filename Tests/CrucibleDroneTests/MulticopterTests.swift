import Foundation
import Testing
import simd

@testable import CrucibleDrone

/// A quadcopter of 1.5 kg on four APC 10×4.7s, against Newton's and Euler's laws.
@Suite struct MulticopterTests {
    /// Arms of 225 mm in an X; the front right and the rear left turn anticlockwise seen from above. Its battery of 4 cells and
    /// 5 A·h is half used, in the flat middle of its curve.
    static func quad(dragArea: Double = 0.05) throws -> Multicopter {
        let propeller = try Propeller(uiuc: "0.15 0.109 21.11\n0.50 0.223 17.06\n0.75 0.197 10.27\n1.00 0.042 5.04", diameter: 0.254, airfoil: .apcSlowFlyer)
        let arm = 0.225 / 2.squareRoot()
        let rotors = [
            Multicopter.Rotor(position: [arm, -arm, 0], spin: 1), Multicopter.Rotor(position: [-arm, arm, 0], spin: 1),
            Multicopter.Rotor(position: [arm, arm, 0], spin: -1), Multicopter.Rotor(position: [-arm, -arm, 0], spin: -1),
        ]
        var battery = try Battery(cells: 4, capacity: 5, resistance: 0.02, curve: Battery.lithiumPolymer(capacity: 5), ratedCurrent: 5)
        battery.draw(10, for: 900)
        return Multicopter(
            mass: 1.5, inertia: [0.015, 0.015, 0.027], dragArea: dragArea, rotors: rotors, motor: Motor(kv: 920, resistance: 0.1, noLoadCurrent: 0.5),
            map: RotorMap(propeller, upTo: 14000), rotorInertia: 1e-4, battery: battery)
    }

    /// The quadcopter hovering: its rotors at the speed the hover throttle settles them at.
    static func hovering() throws -> (Multicopter, Double) {
        var quad = try quad()
        let throttle = quad.hoverThrottle(), speed = quad.settle(throttle: throttle).speed
        quad.state.speeds = [Double](repeating: speed, count: 4)
        return (quad, throttle)
    }

    @Test func aRotorMapReadsThePropellerBetweenItsSteps() throws {
        let propeller = try Propeller(uiuc: "0.15 0.109 21.11\n0.50 0.223 17.06\n0.75 0.197 10.27\n1.00 0.042 5.04", diameter: 0.254, airfoil: .apcSlowFlyer)
        let map = RotorMap(propeller, upTo: 8000, steps: 16)
        // At its steps, the propeller's own numbers; between them, straight; standing, nothing; past its end, its last step on.
        let at5000 = propeller.performance(rpm: 5000, speed: 0), middle = map.at(5250 * .pi / 30)
        #expect(abs(map.at(5000 * .pi / 30).thrust - at5000.thrust) < 1e-9 && abs(map.at(5000 * .pi / 30).torque - at5000.torque) < 1e-12)
        let at5500 = propeller.performance(rpm: 5500, speed: 0)
        #expect(abs(middle.thrust - (at5000.thrust + at5500.thrust) / 2) < 1e-9 && map.at(0) == (0, 0) && map.at(-5) == (0, 0))
        let (last, before) = (map.at(8000 * .pi / 30), map.at(7500 * .pi / 30)), beyond = map.at(8500 * .pi / 30)
        #expect(abs(beyond.thrust - (2 * last.thrust - before.thrust)) < 1e-9 && map.thrust.count == 17 && abs(map.step - 500 * .pi / 30) < 1e-12)
        // With streams: at each stream the propeller's own numbers, between two straight, and past the last stream the last one's.
        let streamed = RotorMap(propeller, upTo: 8000, steps: 16, streams: [0, 10])
        let (still, ten) = (propeller.performance(rpm: 5000, speed: 0), propeller.performance(rpm: 5000, speed: 10))
        #expect(abs(streamed.at(5000 * .pi / 30, stream: 10).thrust - ten.thrust) < 1e-9 && abs(streamed.at(5000 * .pi / 30).thrust - still.thrust) < 1e-9)
        #expect(abs(streamed.at(5000 * .pi / 30, stream: 5).thrust - (still.thrust + ten.thrust) / 2) < 1e-9 && streamed.thrusts.count == 2)
        #expect(streamed.at(5000 * .pi / 30, stream: 20) == streamed.at(5000 * .pi / 30, stream: 10) && streamed.at(5000 * .pi / 30, stream: -3) == streamed.at(5000 * .pi / 30))
    }

    @Test func aHoveringQuadcopterStaysWhereItIs() throws {
        var (quad, throttle) = try Self.hovering()
        // The four rotors' thrust holds up 1.5 kg; for two seconds it stays within a millimetre and level.
        #expect(abs(quad.settle(throttle: throttle).thrust * 4 - 1.5 * 9.80665) < 1e-6 && throttle > 0.3 && throttle < 0.7)
        for _ in 0..<2000 { quad.step(0.001, throttles: [Double](repeating: throttle, count: 4)) }
        #expect(simd_length(quad.state.position) < 1e-3 && simd_length(quad.state.rates) < 1e-9, "\(quad.state.position)")
        #expect(abs(quad.state.attitude.angle) < 1e-9 && abs(simd_length(quad.state.attitude.vector) - 1) < 1e-12 && abs(quad.state.time - 2) < 1e-9)
        // It drew its current for those seconds.
        #expect(quad.battery.drawn > 2.5 && quad.battery.drawn < 2.52)
    }

    @Test func withItsRotorsStoppedItFallsAsGalileoSaid() throws {
        // No thrust and no drag: after a second the body has fallen g/2 and moves at g, to the step's rounding.
        var quad = try Self.quad(dragArea: 0)
        for _ in 0..<100 { quad.step(0.01, throttles: [0, 0, 0, 0]) }
        #expect(abs(quad.state.position.z + 9.80665 / 2) < 1e-9 && abs(quad.state.velocity.z + 9.80665) < 1e-9 && quad.state.speeds == [0, 0, 0, 0])
        #expect(quad.batteryCurrent([0, 0, 0, 0]) == 0)
    }

    @Test func moreThrustOnOneSideRollsItTheOtherWay() throws {
        // A touch more throttle on the two left rotors: once their speed has risen, the frame turns about its x axis by the
        // difference in thrust times the arm over its moment of inertia, the left side going up.
        var (quad, throttle) = try Self.hovering()
        let throttles = [throttle, throttle + 0.02, throttle + 0.02, throttle]
        for _ in 0..<600 { quad.step(0.001, throttles: throttles) }
        let before = quad.state.rates.x
        quad.step(0.0001, throttles: throttles)
        let acceleration = (quad.state.rates.x - before) / 0.0001
        let thrusts = quad.state.speeds.map { quad.map.at($0).thrust }, arm = 0.225 / 2.squareRoot()
        let wanted = arm * (thrusts[1] + thrusts[2] - thrusts[0] - thrusts[3]) / 0.015
        #expect(acceleration > 0 && abs(acceleration / wanted - 1) < 0.02, "\(acceleration) \(wanted)")
        #expect(abs(quad.state.rates.y) < 1e-6 * abs(quad.state.rates.x) + 1e-12)
    }

    @Test func turningOnePairFasterYawsTheFrameTheOtherWay() throws {
        // The anticlockwise pair a little faster, the clockwise pair a little slower: the frame turns clockwise, by their motors'
        // torques, while the thrust stays nearly as it was.
        var (quad, throttle) = try Self.hovering()
        for _ in 0..<300 { quad.step(0.001, throttles: [throttle + 0.02, throttle + 0.02, throttle - 0.02, throttle - 0.02]) }
        #expect(quad.state.rates.z < -0.1 && abs(quad.state.rates.x) < 1e-6 && abs(quad.state.position.z) < 0.01, "\(quad.state.rates) \(quad.state.position)")
    }

    @Test func aRotorFollowsItsThrottleWithItsOwnTime() throws {
        // A step of throttle: the rotor's speed goes nearly in an exponential of the time J / (dQ/dω + 1/(Kv² R)), the propeller's
        // drag and the motor's back voltage resisting together; R the winding's and the battery's that each rotor sees through its
        // throttle, n d² R_b. 63 % of the way after one such time.
        var (quad, throttle) = try Self.hovering()
        let start = quad.state.speeds[0], end = quad.settle(throttle: throttle + 0.05).speed
        let slope = (quad.map.at(start + 1).torque - quad.map.at(start - 1).torque) / 2
        let resistance = 0.1 + 4 * (throttle + 0.05) * (throttle + 0.05) * 0.02
        let time = 1e-4 / (slope + 1 / (quad.motor.velocityConstant * quad.motor.velocityConstant * resistance))
        var reached = 0.0
        while quad.state.speeds[0] < start + (1 - exp(-1)) * (end - start) {
            quad.step(0.0002, throttles: [Double](repeating: throttle + 0.05, count: 4))
            reached = quad.state.time
        }
        #expect(abs(reached / time - 1) < 0.1, "\(reached) \(time)")
    }

    @Test func aTiltedThrustPushesItSideways() throws {
        // Rolled 10° and pushing its weight, it is pushed sideways by g sin 10° and sinks by g (1 − cos 10°), at once.
        var (quad, throttle) = try Self.hovering()
        quad.state.attitude = simd_quatd(angle: 10 * .pi / 180, axis: [1, 0, 0])
        quad.step(1e-4, throttles: [Double](repeating: throttle, count: 4))
        let pushed = quad.state.velocity / 1e-4
        #expect(abs(pushed.y + 9.80665 * sin(10 * Double.pi / 180)) < 1e-3 && abs(pushed.z + 9.80665 * (1 - cos(10 * Double.pi / 180))) < 1e-3, "\(pushed)")
        // A throttle above one is one.
        var (over, full) = (try Self.quad(), try Self.quad())
        over.step(0.01, throttles: [1.5, 1.5, 1.5, 1.5])
        full.step(0.01, throttles: [1, 1, 1, 1])
        #expect(over.state == full.state)
        // The speed controllers' resistance takes its share: less speed for the same throttle.
        let lossy = Multicopter(
            mass: 1.5, inertia: [0.015, 0.015, 0.027], dragArea: 0.05, rotors: quad.rotors, motor: quad.motor, map: quad.map, rotorInertia: 1e-4, controllerResistance: 0.05,
            battery: quad.battery)
        #expect(lossy.settle(throttle: throttle).speed < quad.settle(throttle: throttle).speed - 10)
    }

    @Test func aSpinningBodyKeepsItsMomentAndItsEnergy() throws {
        // Rotors stopped, in no air, spinning 10 rad/s about its z and 1 about its x: Euler's equations turn the spin about, the
        // y rate starting at −ω_x ω_z (I_x − I_z) / I_y = 8 rad/s², while its angular momentum in the world and its energy stay.
        var quad = try Self.quad(dragArea: 0)
        quad.state.rates = [1, 0, 10]
        quad.step(1e-5, throttles: [0, 0, 0, 0])
        #expect(abs(quad.state.rates.y / 1e-5 - 8) < 1e-3, "\(quad.state.rates)")
        let momentum = { (q: Multicopter) in q.state.attitude.act(q.inertia * q.state.rates) }
        let energy = { (q: Multicopter) in 0.5 * simd_dot(q.state.rates, q.inertia * q.state.rates) }
        let (startMomentum, startEnergy) = (momentum(quad), energy(quad))
        for _ in 0..<10000 { quad.step(0.001, throttles: [0, 0, 0, 0]) }
        #expect(simd_length(momentum(quad) - startMomentum) < 1e-6 * simd_length(startMomentum) && abs(energy(quad) / startEnergy - 1) < 1e-6, "\(momentum(quad)) \(startMomentum)")
        #expect(abs(simd_length(quad.state.attitude.vector) - 1) < 1e-12 && simd_length(quad.state.rates - [1, 0, 10]) > 0.1)
    }

    @Test func aWindCarriesItAlongUntilItMovesWithTheAir() throws {
        // Level and hovering in a wind of 5 m/s along x: the air pushes ½ρCdA (w − v)² on it, so the speed it lags the wind by
        // falls as w / (1 + k w t) with k = ½ρCdA / m: after ten seconds it moves at 2.5 m/s.
        var (quad, throttle) = try Self.hovering()
        quad.step(0.001, throttles: [Double](repeating: throttle, count: 4), wind: [5, 0, 0])
        #expect(abs(quad.state.velocity.x / 0.001 - 0.5 * 1.225 * 0.05 * 25 / 1.5) < 0.01)
        for _ in 0..<9999 { quad.step(0.001, throttles: [Double](repeating: throttle, count: 4), wind: [5, 0, 0]) }
        let k = 0.5 * 1.225 * 0.05 / 1.5
        #expect(abs(quad.state.velocity.x - (5 - 5 / (1 + k * 5 * 10))) < 1e-3, "\(quad.state.velocity)")
    }
}
