import Foundation
import simd

/// What the driver's hands ask, turned into the car's controls. A key takes its pedal all the way in a quarter of a second and back
/// as fast, and turns the front wheels at 0.6 rad/s; a game controller's triggers set the pedals at once, and its stick the wheels'
/// share of the angle they are allowed. They are allowed 25°, and at speed no more than asks 10 m/s² of a car of `wheelbase`,
/// atan(L a / v²): a key held at speed asks for a corner, not a spin. Keys and a controller together: each pedal as far as the
/// further of the two asks, the wheels to the sum of the two, within what is allowed.
public struct RideInput: Sendable {
    public enum Key: Sendable, Hashable {
        case throttle, brake, left, right
    }

    /// A game controller's triggers, nought to one, and its stick across, −1 to the right to 1 to the left.
    public struct Stick: Sendable, Equatable {
        public var throttle: Double
        public var brake: Double
        public var steer: Double

        public init(throttle: Double, brake: Double, steer: Double) { (self.throttle, self.brake, self.steer) = (throttle, brake, steer) }
    }

    public let wheelbase: Double
    public private(set) var controls = RideCar.Controls()
    /// Where the keys have taken the throttle and the brake, and the front wheels.
    private var pedals = SIMD2<Double>()
    private var turned = 0.0

    public init(wheelbase: Double) { self.wheelbase = wheelbase }

    /// Moves the controls on by `seconds` with `keys` held and the controller's `stick`, if one is there, at `speed` m/s.
    public mutating func update(keys: Set<Key>, stick: Stick?, speed: Double, seconds: Double) {
        let limit = min(25 * .pi / 180, atan(wheelbase * 10 / (speed * speed)))
        func toward(_ value: Double, _ target: Double, rate: Double) -> Double { value + min(max(target - value, -rate * seconds), rate * seconds) }
        pedals = SIMD2(toward(pedals.x, keys.contains(.throttle) ? 1 : 0, rate: 4), toward(pedals.y, keys.contains(.brake) ? 1 : 0, rate: 4))
        let side = (keys.contains(.left) ? 1.0 : 0) - (keys.contains(.right) ? 1 : 0)
        turned = min(max(toward(turned, side * limit, rate: 0.6), -limit), limit)
        let steer = min(max(turned + (stick?.steer ?? 0) * limit, -limit), limit)
        controls = RideCar.Controls(throttle: max(pedals.x, stick?.throttle ?? 0), brake: max(pedals.y, stick?.brake ?? 0), steer: steer)
    }
}
