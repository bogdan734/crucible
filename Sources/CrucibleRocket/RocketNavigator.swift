import Foundation
import simd
import CrucibleWorld

/// Inertial navigation with satellite fixes. The IMU's readings are integrated strapdown: the attitude turned by the gyros, the velocity
/// by the accelerometers turned to the Earth's axes at the step's middle plus gravity, the position by the velocity. An error-state
/// Kalman filter of fifteen states (position, velocity, attitude, the accelerometers' and the gyros' biases; the first three the true
/// value less the estimate) grows the estimate's uncertainty with the readings' noise and takes it back at every fix of position and velocity:
/// loosely coupled, as Groves (Principles of GNSS, Inertial, and Multisensor Integrated Navigation Systems, 2nd ed., ch. 14) sets it out.
/// The biases' errors are kept the other way round, the estimate less the truth.
public enum RocketNavigator {
    /// What the navigator believes at a reading: s, m, m/s, the attitude, and its own sigma of position and velocity on each axis.
    public struct Estimate: Equatable, Sendable {
        public var time: Double
        public var position: SIMD3<Double>
        public var velocity: SIMD3<Double>
        public var attitude: simd_quatd
        public var positionSigma: SIMD3<Double>
        public var velocitySigma: SIMD3<Double>
    }

    /// The pull of the round Earth at `position`, m/s².
    public static func gravity(_ position: SIMD3<Double>) -> SIMD3<Double> {
        let distance = simd_length(position)
        return -WorldGravity.parameter * position / (distance * distance * distance)
    }

    /// The readings integrated from `start`, known to 0.1 m, 0.01 m/s and a milliradian, the IMU's biases unknown to their sigmas;
    /// each fix corrects the estimate when its time comes.
    public static func track(readings: [RocketIMU.Reading], fixes: [RocketGNSS.Fix], start: RocketTruth, imu: RocketIMU, gnss: RocketGNSS) -> [Estimate] {
        var (position, velocity, attitude) = (start.position, start.velocity, start.attitude)
        var (forceBias, rateBias) = (SIMD3<Double>.zero, SIMD3<Double>.zero)
        var covariance = RocketMatrix(rows: 15, columns: 15)
        for (offset, sigma) in [(0, 0.1), (3, 0.01), (6, 1e-3), (9, imu.accelerometerBias), (12, imu.gyroBias)] {
            for axis in 0..<3 { covariance[offset + axis, offset + axis] = max(sigma * sigma, 1e-12) }
        }
        var (observation, noise) = (RocketMatrix(rows: 6, columns: 15), RocketMatrix(rows: 6, columns: 6))
        for axis in 0..<3 {
            (observation[axis, axis], observation[3 + axis, 3 + axis]) = (1, 1)
            (noise[axis, axis], noise[3 + axis, 3 + axis]) = (gnss.positionNoise * gnss.positionNoise, gnss.velocityNoise * gnss.velocityNoise)
        }
        var estimates: [Estimate] = [], nextFix = 0
        for index in readings.indices {
            if index > 0 {
                let (previous, dt) = (readings[index - 1], readings[index].time - readings[index - 1].time)
                let (force, turn) = (previous.specificForce - forceBias, previous.rate - rateBias)
                let middle = rotated(attitude, by: turn, over: dt / 2), turned = middle.act(force)
                let acceleration = turned + gravity(position)
                position += velocity * dt + acceleration * dt * dt / 2
                velocity += acceleration * dt
                attitude = simd_normalize(rotated(attitude, by: turn, over: dt))
                covariance = propagated(covariance, attitude: attitude, force: turned, position: position, dt: dt, imu: imu)
            }
            while nextFix < fixes.count, fixes[nextFix].time <= readings[index].time + 1e-9 {
                let fix = fixes[nextFix]
                nextFix += 1
                let (offset, drift) = (fix.position - position, fix.velocity - velocity)
                let innovation = RocketMatrix(rows: 6, columns: 1, values: [offset.x, offset.y, offset.z, drift.x, drift.y, drift.z])
                let gain = covariance * observation.transposed * (observation * covariance * observation.transposed + noise).inverse
                let correction = (gain * innovation).values
                let keep = RocketMatrix.identity(15) - gain * observation
                covariance = keep * covariance * keep.transposed + gain * noise * gain.transposed
                position += SIMD3(correction[0], correction[1], correction[2])
                velocity += SIMD3(correction[3], correction[4], correction[5])
                let tilt = SIMD3(correction[6], correction[7], correction[8])
                if simd_length(tilt) > 0 { attitude = simd_normalize(simd_quatd(angle: simd_length(tilt), axis: simd_normalize(tilt)) * attitude) }
                forceBias -= SIMD3(correction[9], correction[10], correction[11])
                rateBias -= SIMD3(correction[12], correction[13], correction[14])
            }
            let sigma = { (offset: Int) in SIMD3(covariance[offset, offset], covariance[offset + 1, offset + 1], covariance[offset + 2, offset + 2]).squareRoot() }
            estimates.append(
                Estimate(time: readings[index].time, position: position, velocity: velocity, attitude: attitude, positionSigma: sigma(0), velocitySigma: sigma(3)))
        }
        return estimates
    }

    /// `attitude` turned at the body's `rate` for `time`.
    private static func rotated(_ attitude: simd_quatd, by rate: SIMD3<Double>, over time: Double) -> simd_quatd {
        let angle = simd_length(rate) * time
        return angle > 0 ? attitude * simd_quatd(angle: angle, axis: simd_normalize(rate)) : attitude
    }

    /// The covariance a step of `dt` grows: Φ = I + F dt with F of the error's motion (the velocity's error from the attitude's across
    /// the specific force `force` in the Earth's axes and from the accelerometers' bias, the attitude's from the gyros' bias, the
    /// position's through gravity's gradient), and the readings' noise into velocity and attitude.
    private static func propagated(_ covariance: RocketMatrix, attitude: simd_quatd, force: SIMD3<Double>, position: SIMD3<Double>, dt: Double, imu: RocketIMU) -> RocketMatrix {
        var transition = RocketMatrix.identity(15)
        let rotation = simd_matrix3x3(attitude), distance = simd_length(position), up = position / distance
        let gradient = WorldGravity.parameter / (distance * distance * distance)
        let skew = [[0, -force.z, force.y], [force.z, 0, -force.x], [-force.y, force.x, 0]]
        for i in 0..<3 {
            transition[i, 3 + i] = dt
            for j in 0..<3 {
                // A bias's error is its estimate less the true bias: the readings less the estimates then err by +C of it.
                transition[3 + i, 6 + j] = -skew[i][j] * dt
                transition[3 + i, 9 + j] = rotation[j][i] * dt
                transition[6 + i, 12 + j] = rotation[j][i] * dt
                transition[3 + i, j] += gradient * (3 * up[i] * up[j] - (i == j ? 1 : 0)) * dt
            }
        }
        var grown = transition * covariance * transition.transposed
        let (forceNoise, rateNoise) = (imu.accelerometerNoise * imu.accelerometerNoise * dt * dt, imu.gyroNoise * imu.gyroNoise * dt * dt)
        for axis in 0..<3 {
            grown[3 + axis, 3 + axis] += forceNoise
            grown[6 + axis, 6 + axis] += rateNoise
        }
        return grown
    }
}
