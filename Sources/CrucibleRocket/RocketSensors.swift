import CrucibleWorld
import Foundation
import simd

/// The true motion at a moment, as a simulation knows it: s, position and velocity round the Earth's centre, the attitude from the
/// body to those axes, the body's rate of turn, rad/s, and the specific force on it in its own axes, m/s² (what pushes it, not gravity).
public struct RocketTruth: Equatable, Sendable {
    public var time: Double
    public var position: SIMD3<Double>
    public var velocity: SIMD3<Double>
    public var attitude: simd_quatd
    public var rate: SIMD3<Double>
    public var specificForce: SIMD3<Double>

    public init(time: Double, position: SIMD3<Double>, velocity: SIMD3<Double>, attitude: simd_quatd, rate: SIMD3<Double>, specificForce: SIMD3<Double>) {
        self.time = time
        self.position = position
        self.velocity = velocity
        self.attitude = attitude
        self.rate = rate
        self.specificForce = specificForce
    }
}

/// An inertial measurement unit: accelerometers and gyros on the body's axes, each with white noise on every reading (σ, m/s² and
/// rad/s) and a bias drawn once (σ) that stays for the flight.
public struct RocketIMU: Equatable, Sendable {
    public var accelerometerNoise: Double
    public var accelerometerBias: Double
    public var gyroNoise: Double
    public var gyroBias: Double

    public init(accelerometerNoise: Double, accelerometerBias: Double, gyroNoise: Double, gyroBias: Double) {
        self.accelerometerNoise = accelerometerNoise
        self.accelerometerBias = accelerometerBias
        self.gyroNoise = gyroNoise
        self.gyroBias = gyroBias
    }

    /// What it reads at a moment: s, m/s² and rad/s on the body's axes.
    public struct Reading: Equatable, Sendable {
        public var time: Double
        public var specificForce: SIMD3<Double>
        public var rate: SIMD3<Double>
    }

    /// Its readings of `truth`, the same for the same `seed`.
    public func measure(_ truth: [RocketTruth], seed: UInt64) -> [Reading] {
        var noise = WorldNoise(seed: seed)
        let (forceBias, rateBias) = (noise.vector(accelerometerBias), noise.vector(gyroBias))
        return truth.map { moment in
            Reading(time: moment.time, specificForce: moment.specificForce + forceBias + noise.vector(accelerometerNoise), rate: moment.rate + rateBias + noise.vector(gyroNoise))
        }
    }
}

/// A satellite receiver: a fix of position and velocity every `interval` s, each with white noise of σ m and m/s on every axis.
public struct RocketGNSS: Equatable, Sendable {
    public var positionNoise: Double
    public var velocityNoise: Double
    public var interval: Double

    public init(positionNoise: Double, velocityNoise: Double, interval: Double) {
        self.positionNoise = positionNoise
        self.velocityNoise = velocityNoise
        self.interval = interval
    }

    public struct Fix: Equatable, Sendable {
        public var time: Double
        public var position: SIMD3<Double>
        public var velocity: SIMD3<Double>
    }

    /// Its fixes of `truth`, at the first moment of each interval, the same for the same `seed`.
    public func measure(_ truth: [RocketTruth], seed: UInt64) -> [Fix] {
        var noise = WorldNoise(seed: seed), next = truth.first?.time ?? 0, fixes: [Fix] = []
        for moment in truth where moment.time >= next - 1e-9 {
            fixes.append(Fix(time: moment.time, position: moment.position + noise.vector(positionNoise), velocity: moment.velocity + noise.vector(velocityNoise)))
            next = moment.time + interval
        }
        return fixes
    }
}
