import Foundation

/// A propeller on a motor fed through a speed controller: the controller switches the battery's voltage so that the motor sees
/// the throttle's share of it on average, less what the controller's own resistance takes, and draws from the battery the
/// throttle's share of the motor's current. Settled, the motor's torque is what the propeller takes.
public struct Drive: Sendable, Equatable {
    /// What the drive settles at: rpm, the propeller's thrust and torque, the motor's current, voltage and shaft power, the
    /// battery's current and power.
    public struct Point: Sendable, Equatable {
        public var rpm: Double
        public var thrust: Double
        public var torque: Double
        public var motorCurrent: Double
        public var motorVoltage: Double
        public var shaftPower: Double
        public var batteryCurrent: Double
        public var batteryPower: Double
    }

    public let motor: Motor
    public let propeller: Propeller
    /// Ohms of the controller's switches and wires, in the motor's path.
    public let controllerResistance: Double

    public init(motor: Motor, propeller: Propeller, controllerResistance: Double = 0) {
        (self.motor, self.propeller, self.controllerResistance) = (motor, propeller, controllerResistance)
    }

    /// The drive at `throttle`, nought to one, on `battery` volts, in an axial stream of `speed` m/s.
    public func settle(throttle: Double, battery: Double, speed: Double = 0, air: Propeller.Air = Propeller.Air()) -> Point {
        let share = min(max(throttle, 0), 1), average = share * battery, winding = motor.resistance + controllerResistance
        func current(_ omega: Double) -> Double { (average - omega / motor.velocityConstant) / winding }
        /// The motor's torque less the propeller's at `omega` rad/s.
        func excess(_ omega: Double) -> Double {
            (current(omega) - motor.noLoadCurrent) / motor.velocityConstant - propeller.performance(rpm: omega * 30 / .pi, speed: speed, air: air).torque
        }
        // From standing, where the motor's torque is its most, to the speed its voltage turns it unloaded, where it has none.
        var (low, high) = (1e-6, motor.velocityConstant * average)
        guard high > low, excess(low) > 0 else {
            return Point(rpm: 0, thrust: 0, torque: 0, motorCurrent: current(0), motorVoltage: average - current(0) * controllerResistance, shaftPower: 0,
                batteryCurrent: share * current(0), batteryPower: share * current(0) * battery)
        }
        for _ in 0..<60 {
            let middle = (low + high) / 2
            if excess(middle) > 0 { low = middle } else { high = middle }
        }
        let omega = (low + high) / 2, amperes = current(omega), found = propeller.performance(rpm: omega * 30 / .pi, speed: speed, air: air)
        return Point(
            rpm: omega * 30 / .pi, thrust: found.thrust, torque: found.torque, motorCurrent: amperes, motorVoltage: average - amperes * controllerResistance,
            shaftPower: omega * (amperes - motor.noLoadCurrent) / motor.velocityConstant, batteryCurrent: share * amperes, batteryPower: share * amperes * battery)
    }
}
