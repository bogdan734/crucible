import Foundation
import simd

/// A fixed-wing drone as a rigid body of six degrees of freedom in the frames of flight mechanics: the world north, east and down,
/// the body forward, right and down. The air it flies through gives its angle of attack α, its sideslip β and its dynamic pressure;
/// the airframe's coefficients give lift, drag and side force and the three moments, its control surfaces adding theirs; its
/// propeller, on a motor fed by its battery, pushes along its x, the propeller's torque rolling it back. Stepped by RK4, as the
/// multicopter is.
public struct FixedWing: Sendable {
    /// Elevator, aileron and rudder, rad, each within ±0.4; and throttle, nought to one.
    public struct Controls: Sendable, Equatable {
        public var elevator = 0.0
        public var aileron = 0.0
        public var rudder = 0.0
        public var throttle = 0.0

        public init(elevator: Double = 0, aileron: Double = 0, rudder: Double = 0, throttle: Double = 0) {
            (self.elevator, self.aileron, self.rudder, self.throttle) = (elevator, aileron, rudder, throttle)
        }
    }

    /// m and m/s north, east and down; the attitude from the body to the world; rad/s about the body's axes; the propeller's rad/s.
    public struct State: Sendable, Equatable {
        public var position = SIMD3<Double>()
        public var velocity = SIMD3<Double>()
        public var attitude = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
        public var rates = SIMD3<Double>()
        public var rotor = 0.0
        public var time = 0.0

        public init() {}

        /// m up, and the Euler angles roll, pitch and heading, rad.
        public var height: Double { -position.z }
        public var angles: (roll: Double, pitch: Double, heading: Double) {
            let q = attitude
            let roll = atan2(2 * (q.real * q.imag.x + q.imag.y * q.imag.z), 1 - 2 * (q.imag.x * q.imag.x + q.imag.y * q.imag.y))
            let pitch = asin(min(max(2 * (q.real * q.imag.y - q.imag.z * q.imag.x), -1), 1))
            let heading = atan2(2 * (q.real * q.imag.z + q.imag.x * q.imag.y), 1 - 2 * (q.imag.y * q.imag.y + q.imag.z * q.imag.z))
            return (roll, pitch, heading)
        }
    }

    /// What the air does to the airframe at a state: speed, α, β, the forces in the body and the moments about it.
    public struct Air: Sendable, Equatable {
        public var speed: Double
        public var attack: Double
        public var sideslip: Double
        public var lift: Double
        public var drag: Double
        public var force: SIMD3<Double>
        public var moment: SIMD3<Double>
    }

    public let airframe: Airframe
    public let motor: Motor
    public let map: RotorMap
    public let rotorInertia: Double
    public private(set) var battery: Battery
    public var state = State()
    public var density = 1.225

    public init(airframe: Airframe = Airframe(), motor: Motor, map: RotorMap, rotorInertia: Double, battery: Battery) {
        (self.airframe, self.motor, self.map, self.rotorInertia, self.battery) = (airframe, motor, map, rotorInertia, battery)
    }

    /// Level flight northwards at `speed` m/s in still air: the angle of attack, which is the pitch; the elevator that holds it;
    /// the aileron that holds the motor's torque off and the rudder that holds the aileron's yaw off; the throttle whose thrust holds
    /// the speed; and the state flying so, the propeller turning as fast as that throttle turns it. Lift and the weight's share
    /// across balance, the three moments are nought, thrust and the weight's share along balance drag.
    public func trim(speed: Double) -> (attack: Double, controls: Controls, state: State) {
        let a = airframe, pressure = 0.5 * density * speed * speed * a.area, weight = a.mass * Multicopter.gravity
        var (attack, elevator, lift) = (0.05, 0.0, 0.5)
        for _ in 0..<60 {
            let drag = a.leastDrag + a.inducedDrag * lift * lift
            lift = (weight * cos(attack) - pressure * drag * sin(attack)) / (pressure * cos(attack))
            elevator = -(a.pitchMoment + a.pitchStiffness * attack) / a.elevatorPitch
            attack = (lift - a.elevatorLift * elevator) / a.liftSlope + a.noLift
            // The elevator's moment and its lift change each other; one more round of the moment with the new angle.
            elevator = -(a.pitchMoment + a.pitchStiffness * attack) / a.elevatorPitch
        }
        let drag = a.leastDrag + a.inducedDrag * lift * lift
        let thrust = weight * sin(attack) + pressure * (drag * cos(attack) - lift * sin(attack)), stream = speed * cos(attack)
        // The propeller's speed for that thrust in that stream, and the motor's throttle for that speed.
        var (low, high) = (0.0, map.step * Double(map.thrust.count - 1))
        for _ in 0..<60 {
            let middle = (low + high) / 2
            if map.at(middle, stream: stream).thrust < thrust { low = middle } else { high = middle }
        }
        let rotor = (low + high) / 2, current = motor.noLoadCurrent + motor.velocityConstant * map.at(rotor, stream: stream).torque
        let needed = rotor / motor.velocityConstant + current * motor.resistance
        var throttle = min(needed / battery.voltage(current: 0), 1)
        for _ in 0..<3 { throttle = min(needed / battery.voltage(current: throttle * current), 1) }
        let torque = map.at(rotor, stream: stream).torque, aileron = torque / (pressure * a.span * a.aileronRoll)
        let rudder = -a.aileronYaw * aileron / a.rudderYaw
        var trimmed = state
        trimmed.velocity = SIMD3(speed, 0, 0)
        trimmed.attitude = simd_quatd(angle: attack, axis: [0, 1, 0])
        (trimmed.rates, trimmed.rotor) = (SIMD3(), rotor)
        return (attack, Controls(elevator: elevator, aileron: aileron, rudder: rudder, throttle: throttle), trimmed)
    }

    /// Seconds it flies level at `speed` m/s in still air from the charge its battery now has, reckoned as a multicopter's hover
    /// is: until `discharge` of the battery's capacity is drawn, or its voltage under load falls to `cutoff` V a cell, or the trim
    /// needs the throttle at its stop; in steps of `step` seconds, trimmed again in each as the battery sags.
    public func cruiseTime(speed: Double, discharge: Double = 0.85, cutoff: Double = 3.5, step: Double = 10) -> Double {
        var (wing, seconds) = (self, 0.0)
        while true {
            let trim = wing.trim(speed: speed), throttle = trim.controls.throttle
            let current = throttle * wing.motorCurrent(throttle, trim.state.rotor, wing.battery.voltage(current: 0))
            guard throttle < 0.999, 1 - wing.battery.charge < discharge, wing.battery.voltage(current: current) > cutoff * Double(battery.cells) else {
                return seconds
            }
            wing.battery.draw(current, for: step)
            seconds += step
        }
    }

    /// The air's action on the airframe at `s` under `controls`, the wind `wind` m/s in the world.
    public func air(_ s: State, _ controls: Controls, wind: SIMD3<Double> = SIMD3()) -> Air {
        let a = airframe, flow = s.attitude.inverse.act(s.velocity - wind), speed = max(simd_length(flow), 0.1)
        let attack = atan2(flow.z, flow.x), sideslip = asin(min(max(flow.y / speed, -1), 1)), pressure = 0.5 * density * speed * speed
        let (p, q, r) = (s.rates.x * a.span / (2 * speed), s.rates.y * a.chord / (2 * speed), s.rates.z * a.span / (2 * speed))
        let lift = min(max(a.liftSlope * (attack - a.noLift) + a.pitchLift * q + a.elevatorLift * controls.elevator, -a.maximumLift), a.maximumLift)
        let drag = a.leastDrag + a.inducedDrag * lift * lift, side = a.sideslipSide * sideslip + a.rudderSide * controls.rudder
        let roll = a.sideslipRoll * sideslip + a.rollDamping * p + a.yawRoll * r + a.aileronRoll * controls.aileron + a.rudderRoll * controls.rudder
        let pitch = a.pitchMoment + a.pitchStiffness * attack + a.pitchDamping * q + a.elevatorPitch * controls.elevator
        let yaw = a.sideslipYaw * sideslip + a.rollYaw * p + a.yawDamping * r + a.rudderYaw * controls.rudder + a.aileronYaw * controls.aileron
        let force = pressure * a.area * SIMD3(-drag * cos(attack) + lift * sin(attack), side, -drag * sin(attack) - lift * cos(attack))
        let moment = pressure * a.area * SIMD3(a.span * roll, a.chord * pitch, a.span * yaw)
        return Air(speed: speed, attack: attack, sideslip: sideslip, lift: lift, drag: drag, force: force, moment: moment)
    }

    /// Advances `seconds` under `controls` in a wind of `wind` m/s.
    public mutating func step(_ seconds: Double, controls given: Controls, wind: SIMD3<Double> = SIMD3()) {
        let controls = Controls(
            elevator: min(max(given.elevator, -0.4), 0.4), aileron: min(max(given.aileron, -0.4), 0.4), rudder: min(max(given.rudder, -0.4), 0.4),
            throttle: min(max(given.throttle, 0), 1))
        let current = controls.throttle * motorCurrent(controls.throttle, state.rotor, battery.voltage(current: 0)), volts = battery.voltage(current: current)
        func rate(_ s: State) -> State { derivative(s, controls, volts, wind) }
        let one = rate(state), two = rate(state.advanced(by: one, seconds / 2)), three = rate(state.advanced(by: two, seconds / 2))
        let four = rate(state.advanced(by: three, seconds))
        var next = state.advanced(by: one.advanced(by: four, 1).advanced(by: two.advanced(by: three, 1), 2), seconds / 6)
        next.attitude = simd_normalize(next.attitude)
        next.rotor = max(next.rotor, 0)
        next.time = state.time + seconds
        state = next
        battery.draw(current, for: seconds)
    }

    /// The motor's amperes at `throttle` and the propeller's `speed` rad/s on `volts`.
    private func motorCurrent(_ throttle: Double, _ speed: Double, _ volts: Double) -> Double {
        (throttle * volts - speed / motor.velocityConstant) / motor.resistance
    }

    private func derivative(_ s: State, _ controls: Controls, _ volts: Double, _ wind: SIMD3<Double>) -> State {
        let air = air(s, controls, wind: wind), stream = max(s.attitude.inverse.act(s.velocity - wind).x, 0)
        let pushed = map.at(s.rotor, stream: stream)
        let motorTorque = (motorCurrent(controls.throttle, s.rotor, volts) - motor.noLoadCurrent) / motor.velocityConstant
        let force = air.force + SIMD3(pushed.thrust, 0, 0), moment = air.moment + SIMD3(-motorTorque, 0, 0)
        var change = State()
        change.position = s.velocity
        change.velocity = s.attitude.act(force) / airframe.mass + SIMD3(0, 0, Multicopter.gravity)
        change.rates = (moment - simd_cross(s.rates, airframe.inertia * s.rates)) / airframe.inertia
        change.attitude = simd_quatd(vector: 0.5 * (s.attitude * simd_quatd(ix: s.rates.x, iy: s.rates.y, iz: s.rates.z, r: 0)).vector)
        change.rotor = (motorTorque - pushed.torque) / rotorInertia
        return change
    }
}

extension FixedWing.State {
    func advanced(by rate: FixedWing.State, _ seconds: Double) -> FixedWing.State {
        var next = self
        next.position += seconds * rate.position
        next.velocity += seconds * rate.velocity
        next.rates += seconds * rate.rates
        next.attitude = simd_quatd(vector: attitude.vector + seconds * rate.attitude.vector)
        next.rotor += seconds * rate.rotor
        return next
    }
}
