import Foundation
import simd

/// A multicopter's autopilot as a cascade of loops, each slower than the one inside it (as PX4's and ArduPilot's are): the position
/// error asks for a velocity, the velocity error for an acceleration, and the acceleration with gravity for a thrust along a
/// direction; that direction with the yaw asked for is an attitude, whose error asks for rates of turn, whose error asks for
/// torques. The mixer shares the thrust and the torques among the rotors, and each rotor's thrust is turned into its throttle
/// through the rotor's own steady curve.
public struct Autopilot: Sendable {
    /// The gains: 1/s for position and attitude, 1/s and 1/s² for velocity, 1/s for the rates of turn. The inner two were
    /// chosen by flying the quadcopter of the tests: tilt overshoots its limit by less than a tenth, rotors lagging some 90 ms.
    public struct Gains: Sendable, Equatable {
        public var position = SIMD3<Double>(1, 1, 1.5)
        public var velocity = SIMD3<Double>(2.5, 2.5, 4)
        public var velocityIntegral = SIMD3<Double>(0.5, 0.5, 1)
        public var attitude = SIMD3<Double>(5, 5, 3)
        public var rate = SIMD3<Double>(15, 15, 8)
        /// m/s the position loop asks for at most, across and up; rad of tilt at most.
        public var horizontalSpeed = 5.0
        public var verticalSpeed = 2.0
        public var tilt = 0.6

        public init() {}
    }

    public var gains = Gains()
    /// Where to be, m in the world, and which way to face, rad from the world's x anticlockwise seen from above.
    public var target = SIMD3<Double>()
    public var heading = 0.0
    private var velocityIntegral = SIMD3<Double>()

    public init() {}

    /// The throttles for `drone` for the next `seconds`, flying by `seen`, what its navigation makes of its state: its true state
    /// unless told.
    public mutating func throttles(for drone: Multicopter, seen: Multicopter.State? = nil, seconds: Double) -> [Double] {
        let state = seen ?? drone.state, weight = Multicopter.gravity
        // Position to velocity, held to the speeds allowed.
        var velocity = gains.position * (target - state.position)
        let across = simd_length(SIMD2(velocity.x, velocity.y))
        if across > gains.horizontalSpeed { velocity *= SIMD3(gains.horizontalSpeed / across, gains.horizontalSpeed / across, 1) }
        velocity.z = min(max(velocity.z, -gains.verticalSpeed), gains.verticalSpeed)
        // Velocity to acceleration, gravity's taken out.
        let miss = velocity - state.velocity
        velocityIntegral += miss * seconds
        var acceleration = gains.velocity * miss + gains.velocityIntegral * velocityIntegral + SIMD3(0, 0, weight)
        // No more tilt than allowed, and never pushing down.
        acceleration.z = max(acceleration.z, 0.2 * weight)
        let lean = simd_length(SIMD2(acceleration.x, acceleration.y)), most = acceleration.z * tan(gains.tilt)
        if lean > most { (acceleration.x, acceleration.y) = (acceleration.x * most / lean, acceleration.y * most / lean) }
        // The thrust's direction and the heading make the attitude asked for.
        let up = simd_normalize(acceleration), facing = SIMD3(cos(heading), sin(heading), 0)
        let side = simd_normalize(simd_cross(up, facing)), forward = simd_cross(side, up)
        let wanted = simd_quatd(simd_double3x3(columns: (forward, side, up)))
        let thrust = drone.mass * simd_dot(acceleration, state.attitude.act(SIMD3(0, 0, 1)))
        // Attitude to rates: the error's axis times its angle, in the frame.
        var error = state.attitude.inverse * wanted
        if error.real < 0 { error = simd_quatd(vector: -error.vector) }
        let rates = gains.attitude * 2 * error.imag
        // Rates to torques, the body's own turning taken into account.
        let torque = drone.inertia * gains.rate * (rates - state.rates) + simd_cross(state.rates, drone.inertia * state.rates)
        return mix(drone, thrust: thrust, torque: torque)
    }

    /// Shares `thrust` and `torque` among the rotors and turns each rotor's thrust into its throttle.
    func mix(_ drone: Multicopter, thrust: Double, torque: SIMD3<Double>) -> [Double] {
        let count = Double(drone.rotors.count), hover = drone.mass * Multicopter.gravity / count
        let near = drone.map.at(drone.map.speed(forThrust: hover)), ratio = near.torque / near.thrust
        // Each rotor's share: an even part of the thrust, and parts of the roll and pitch torques by where it sits, and of the yaw
        // torque by which way it turns.
        let rollSum = drone.rotors.map { $0.position.y * $0.position.y }.reduce(0, +), pitchSum = drone.rotors.map { $0.position.x * $0.position.x }.reduce(0, +)
        return drone.rotors.map { rotor in
            let share = thrust / count + torque.x * rotor.position.y / rollSum - torque.y * rotor.position.x / pitchSum - torque.z * rotor.spin / (count * ratio)
            return drone.throttle(forThrust: share)
        }
    }
}
