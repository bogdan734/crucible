import Foundation
import simd

/// A multicopter as a rigid body of six degrees of freedom with a rotor at each arm. Each rotor's speed follows its motor's torque
/// less its propeller's, over the rotor's inertia; its thrust pushes along the frame's up, and the frame takes back the motor's
/// torque about that axis. The body falls under gravity, is dragged by the air it moves through, and turns by Euler's equations.
/// The world's z is up; the frame's x points forward and its z up. The state is stepped by the classical fourth-order Runge–Kutta
/// method, the battery's voltage held over a step and its charge drawn after it.
public struct Multicopter: Sendable {
    /// A rotor: where it sits on the frame, m, and which way it turns: +1 anticlockwise seen from above, −1 clockwise.
    public struct Rotor: Sendable, Equatable {
        public var position: SIMD3<Double>
        public var spin: Double

        public init(position: SIMD3<Double>, spin: Double) { (self.position, self.spin) = (position, spin) }
    }

    /// Where the body is and how it moves: m and m/s in the world, its attitude from the frame to the world, rad/s in the frame,
    /// and each rotor's rad/s.
    public struct State: Sendable, Equatable {
        public var position = SIMD3<Double>()
        public var velocity = SIMD3<Double>()
        public var attitude = simd_quatd(ix: 0, iy: 0, iz: 0, r: 1)
        public var rates = SIMD3<Double>()
        public var speeds: [Double]
        public var time = 0.0
    }

    public static let gravity = 9.80665

    /// kg, the principal moments of inertia about the frame's axes, kg·m², and the drag coefficient times the area, m².
    public let mass: Double
    public let inertia: SIMD3<Double>
    public let dragArea: Double
    public let rotors: [Rotor]
    public let motor: Motor
    public let map: RotorMap
    /// kg·m² of a propeller with its motor's bell, and the ohms of each speed controller.
    public let rotorInertia: Double
    public let controllerResistance: Double
    public private(set) var battery: Battery
    public var state: State
    public var air = Propeller.Air()

    public init(
        mass: Double, inertia: SIMD3<Double>, dragArea: Double, rotors: [Rotor], motor: Motor, map: RotorMap, rotorInertia: Double, controllerResistance: Double = 0,
        battery: Battery
    ) {
        (self.mass, self.inertia, self.dragArea, self.rotors, self.motor, self.map) = (mass, inertia, dragArea, rotors, motor, map)
        (self.rotorInertia, self.controllerResistance, self.battery) = (rotorInertia, controllerResistance, battery)
        state = State(speeds: [Double](repeating: 0, count: rotors.count))
    }

    /// The speed the rotors settle at, all of them under `throttle` in still air, on the battery as it now is and as their
    /// current sags it, and the thrust each pushes.
    public func settle(throttle: Double) -> (speed: Double, thrust: Double) {
        var (volts, speed) = (battery.voltage(current: 0), 0.0)
        for _ in 0..<4 {
            var (low, high) = (0.0, motor.velocityConstant * min(max(throttle, 0), 1) * volts)
            for _ in 0..<60 {
                let middle = (low + high) / 2
                let excess = (motorCurrent(throttle, middle, volts) - motor.noLoadCurrent) / motor.velocityConstant - map.at(middle).torque
                if excess > 0 { low = middle } else { high = middle }
            }
            speed = (low + high) / 2
            volts = battery.voltage(current: Double(rotors.count) * min(max(throttle, 0), 1) * motorCurrent(throttle, speed, volts))
        }
        return (speed, map.at(speed).thrust)
    }

    /// The throttle at which a rotor settles at `thrust` N, all of them pushing as much: the speed that thrust needs, the current
    /// its torque needs, I = I₀ + Kv Q, and the voltage both need, as a share of what the battery gives them.
    public func throttle(forThrust thrust: Double) -> Double {
        let speed = map.speed(forThrust: thrust), current = motor.noLoadCurrent + motor.velocityConstant * map.at(speed).torque
        let needed = speed / motor.velocityConstant + current * (motor.resistance + controllerResistance)
        var share = min(needed / battery.voltage(current: 0), 1)
        for _ in 0..<3 {
            let volts = battery.voltage(current: Double(rotors.count) * share * current)
            share = volts > needed ? needed / volts : 1
        }
        return max(share, 0)
    }

    /// The throttle at which the rotors together hold the body up.
    public func hoverThrottle() -> Double {
        var (low, high) = (0.0, 1.0)
        for _ in 0..<50 {
            let middle = (low + high) / 2
            if settle(throttle: middle).thrust * Double(rotors.count) < mass * Self.gravity { low = middle } else { high = middle }
        }
        return (low + high) / 2
    }

    /// Amperes the battery gives at the state's rotor speeds and `throttles`, the voltage they sag it to found by going round
    /// twice.
    public func batteryCurrent(_ throttles: [Double]) -> Double {
        var (volts, current) = (battery.voltage(current: 0), 0.0)
        for _ in 0..<3 {
            current = zip(throttles, state.speeds).map { throttle, speed in min(max(throttle, 0), 1) * motorCurrent(throttle, speed, volts) }.reduce(0, +)
            volts = battery.voltage(current: current)
        }
        return current
    }

    /// Seconds it hovers in still air from the charge its battery now has until `discharge` of the battery's capacity is drawn
    /// — 85 %, as eCalc's sizing reckons a flight — or its voltage under the hover's load falls to `cutoff` V a cell — 3.5 V,
    /// a low-battery failsafe's 10.5 V on three cells — or the hover needs the throttle at its stop; in steps of `step` seconds,
    /// the hover's throttle found again in each as the battery sags.
    public func hoverTime(discharge: Double = 0.85, cutoff: Double = 3.5, step: Double = 10) -> Double {
        var (copter, seconds) = (self, 0.0)
        while true {
            let throttle = copter.hoverThrottle()
            copter.state.speeds = [Double](repeating: copter.settle(throttle: throttle).speed, count: rotors.count)
            let current = copter.batteryCurrent([Double](repeating: throttle, count: rotors.count))
            guard throttle < 0.999, 1 - copter.battery.charge < discharge, copter.battery.voltage(current: current) > cutoff * Double(battery.cells) else {
                return seconds
            }
            copter.battery.draw(current, for: step)
            seconds += step
        }
    }

    /// Advances `seconds` at `throttles`, one to a rotor, nought to one, in a wind of `wind` m/s.
    public mutating func step(_ seconds: Double, throttles: [Double], wind: SIMD3<Double> = SIMD3()) {
        let current = batteryCurrent(throttles), volts = battery.voltage(current: current)
        func rate(_ s: State) -> State { derivative(s, throttles, volts, wind) }
        let one = rate(state), two = rate(state.advanced(by: one, seconds / 2)), three = rate(state.advanced(by: two, seconds / 2))
        let four = rate(state.advanced(by: three, seconds))
        // The rates at the start and the end weigh once, the two in the middle twice.
        let ends = one.advanced(by: four, 1), middles = two.advanced(by: three, 1)
        var next = state.advanced(by: ends.advanced(by: middles, 2), seconds / 6)
        next.attitude = simd_normalize(next.attitude)
        next.speeds = next.speeds.map { max($0, 0) }
        next.time = state.time + seconds
        state = next
        battery.draw(current, for: seconds)
    }

    /// The motor's amperes at `throttle` and `speed` rad/s on `volts` of battery.
    private func motorCurrent(_ throttle: Double, _ speed: Double, _ volts: Double) -> Double {
        (min(max(throttle, 0), 1) * volts - speed / motor.velocityConstant) / (motor.resistance + controllerResistance)
    }

    /// How fast every part of the state changes.
    private func derivative(_ s: State, _ throttles: [Double], _ volts: Double, _ wind: SIMD3<Double>) -> State {
        var force = SIMD3<Double>(0, 0, -mass * Self.gravity), moment = SIMD3<Double>()
        var speeds = [Double](repeating: 0, count: rotors.count)
        for (index, rotor) in rotors.enumerated() {
            let pushed = map.at(s.speeds[index]), motorTorque = (motorCurrent(throttles[index], s.speeds[index], volts) - motor.noLoadCurrent) / motor.velocityConstant
            speeds[index] = (motorTorque - pushed.torque) / rotorInertia
            let thrust = SIMD3<Double>(0, 0, pushed.thrust)
            force += s.attitude.act(thrust)
            moment += simd_cross(rotor.position, thrust) + SIMD3(0, 0, -rotor.spin * motorTorque)
        }
        let flow = s.velocity - wind
        force -= 0.5 * air.density * dragArea * simd_length(flow) * flow
        let spin = inertia * s.rates
        var change = State(speeds: speeds)
        change.position = s.velocity
        change.velocity = force / mass
        change.rates = (moment - simd_cross(s.rates, spin)) / inertia
        change.attitude = simd_quatd(vector: 0.5 * (s.attitude * simd_quatd(ix: s.rates.x, iy: s.rates.y, iz: s.rates.z, r: 0)).vector)
        return change
    }
}

extension Multicopter.State {
    /// The state `seconds` along a rate of change.
    func advanced(by rate: Multicopter.State, _ seconds: Double) -> Multicopter.State {
        var next = self
        next.position += seconds * rate.position
        next.velocity += seconds * rate.velocity
        next.rates += seconds * rate.rates
        next.attitude = simd_quatd(vector: attitude.vector + seconds * rate.attitude.vector)
        next.speeds = speeds.indices.map { speeds[$0] + seconds * rate.speeds[$0] }
        return next
    }
}
