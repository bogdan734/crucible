import CrucibleWorld
import Foundation
import simd

/// What a drone's instruments read of its true state, each with its noise, drawn from a seeded source so a flight can be flown again:
/// the gyroscope's rates of turn and the accelerometer's specific force in the frame, each with a fixed bias; the satellites' position
/// and velocity; the barometer's height; the compass's heading.
public struct Instruments: Sendable {
    /// The spread of each reading and the instruments' biases: rad/s and m/s² a sample of the inertial unit, m across and up and m/s
    /// of the satellites, m of the barometer, rad of the compass. Typical of the small drones' parts, not of one part's sheet (не
    /// проверено).
    public struct Spreads: Sendable, Equatable {
        public var gyro = 0.003
        public var gyroBias = SIMD3<Double>(0.002, -0.001, 0.0015)
        public var accelerometer = 0.05
        public var accelerometerBias = SIMD3<Double>(0.03, -0.02, 0.04)
        public var across = 0.7
        public var up = 1.2
        public var speed = 0.1
        public var barometer = 0.3
        public var compass = 0.03

        public init() {}
    }

    public var spreads = Spreads()
    private var noise: WorldNoise

    public init(seed: UInt64) { noise = WorldNoise(seed: seed) }

    /// The inertial unit's rates of turn and specific force, for a body in `state` accelerating at `acceleration` m/s² in the world.
    public mutating func inertial(_ state: Multicopter.State, acceleration: SIMD3<Double>) -> (rates: SIMD3<Double>, force: SIMD3<Double>) {
        let felt = state.attitude.inverse.act(acceleration + SIMD3(0, 0, Multicopter.gravity))
        return (state.rates + spreads.gyroBias + noise.vector(spreads.gyro), felt + spreads.accelerometerBias + noise.vector(spreads.accelerometer))
    }

    /// The satellites' position and velocity.
    public mutating func satellites(_ state: Multicopter.State) -> (position: SIMD3<Double>, velocity: SIMD3<Double>) {
        let position = state.position + SIMD3(noise.gaussian(spreads.across), noise.gaussian(spreads.across), noise.gaussian(spreads.up))
        return (position, state.velocity + noise.vector(spreads.speed))
    }

    /// The barometer's height.
    public mutating func barometer(_ state: Multicopter.State) -> Double { state.position.z + noise.gaussian(spreads.barometer) }

    /// The compass's heading, rad from the world's x anticlockwise seen from above.
    public mutating func compass(_ state: Multicopter.State) -> Double {
        let facing = state.attitude.act(SIMD3(1, 0, 0))
        return atan2(facing.y, facing.x) + noise.gaussian(spreads.compass)
    }
}
