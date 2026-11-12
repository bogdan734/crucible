import Foundation
import Testing
import simd
import CrucibleWorld

@testable import CrucibleRocket

/// Inertial navigation with satellite fixes: what the sensors read, and the Kalman filter that keeps the estimate honest.
@Suite struct RocketNavigationTests {
    /// The true motion: from the pad on the equator, pushed along the body's axis at 2 g while the body pitches over at 0.01 rad/s,
    /// for `seconds`, at 100 samples a second, by fourth-order steps of the same models the navigator uses.
    private func truth(seconds: Double) -> [RocketTruth] {
        let force = SIMD3<Double>(2 * 9.80665, 0, 0), rate = SIMD3<Double>(0, 0, 0.01), dt = 0.01
        var (position, velocity) = (SIMD3(WorldGravity.radius, 0, 0), SIMD3<Double>.zero)
        var attitude = simd_quatd(angle: 0, axis: SIMD3(0, 0, 1))
        var samples: [RocketTruth] = []
        for index in 0...Int(seconds / dt) {
            samples.append(RocketTruth(time: Double(index) * dt, position: position, velocity: velocity, attitude: attitude, rate: rate, specificForce: force))
            func acceleration(_ p: SIMD3<Double>, _ q: simd_quatd) -> SIMD3<Double> { q.act(force) + RocketNavigator.gravity(p) }
            func turned(_ q: simd_quatd, _ t: Double) -> simd_quatd { q * simd_quatd(angle: simd_length(rate) * t, axis: simd_normalize(rate)) }
            let (q0, qh, q1) = (attitude, turned(attitude, dt / 2), turned(attitude, dt))
            let k1v = acceleration(position, q0), k1p = velocity
            let k2v = acceleration(position + k1p * dt / 2, qh), k2p = velocity + k1v * dt / 2
            let k3v = acceleration(position + k2p * dt / 2, qh), k3p = velocity + k2v * dt / 2
            let k4v = acceleration(position + k3p * dt, q1), k4p = velocity + k3v * dt
            let (pathMiddle, pushMiddle): (SIMD3<Double>, SIMD3<Double>) = (k2p + k3p, k2v + k3v)
            let (pathSum, pushSum): (SIMD3<Double>, SIMD3<Double>) = (k1p + 2 * pathMiddle + k4p, k1v + 2 * pushMiddle + k4v)
            position += pathSum * (dt / 6)
            velocity += pushSum * (dt / 6)
            attitude = q1
        }
        return samples
    }

    private let imu = RocketIMU(accelerometerNoise: 0.01, accelerometerBias: 0.05, gyroNoise: 1e-4, gyroBias: 1e-4)
    private let gnss = RocketGNSS(positionNoise: 3, velocityNoise: 0.1, interval: 0.1)

    @Test func theAccelerometerFeelsThePushNotTheFall() {
        // On the pad the pad pushes up at g; a perfect accelerometer reads that along the body's axis, and nothing falling free.
        let still = RocketTruth(
            time: 0, position: SIMD3(WorldGravity.radius, 0, 0), velocity: .zero, attitude: simd_quatd(angle: 0, axis: SIMD3(0, 0, 1)), rate: .zero,
            specificForce: -RocketNavigator.gravity(SIMD3(WorldGravity.radius, 0, 0)))
        let perfect = RocketIMU(accelerometerNoise: 0, accelerometerBias: 0, gyroNoise: 0, gyroBias: 0)
        let reading = perfect.measure([still], seed: 1)[0]
        #expect(abs(reading.specificForce.x - WorldGravity.at(altitude: 0)) < 1e-12 && reading.rate == .zero, "\(reading)")
        // A biased one without noise errs by the same vector at every reading, as large as its sigma or so.
        let biased = RocketIMU(accelerometerNoise: 0, accelerometerBias: 0.05, gyroNoise: 0, gyroBias: 1e-4).measure(Array(repeating: still, count: 10), seed: 3)
        let (force, turn) = (biased[0].specificForce - still.specificForce, biased[0].rate)
        #expect(biased.allSatisfy { $0.specificForce - still.specificForce == force && $0.rate == turn })
        #expect((0.005...0.25).contains(simd_length(force)) && (1e-5...5e-4).contains(simd_length(turn)), "\(force), \(turn)")
    }

    @Test func theFilterKeepsItsErrorWithinThreeSigma() throws {
        // A minute of the pitching climb: the filter's error stays inside three of its own sigmas on every axis at the end, its
        // normalised squared position error averages near the three degrees of freedom (1.9 when this was written), and it knows the
        // position to under a metre, a third of one fix's sigma (0.23 m).
        let path = truth(seconds: 60)
        #expect(gnss.measure(path, seed: 11).count == 601, "a fix every 0.1 s for a minute and its first moment")
        let estimates = RocketNavigator.track(readings: imu.measure(path, seed: 7), fixes: gnss.measure(path, seed: 11), start: path[0], imu: imu, gnss: gnss)
        let last = try #require(estimates.last), end = path[path.count - 1]
        let error = end.position - last.position
        for axis in 0..<3 { #expect(abs(error[axis]) < 3 * last.positionSigma[axis], "axis \(axis): \(error[axis]) m against σ \(last.positionSigma[axis])") }
        let late = estimates.filter { $0.time > 30 }
        let truthAt = Dictionary(uniqueKeysWithValues: path.map { (Int(($0.time * 100).rounded()), $0) })
        let normalised: [Double] = late.map { estimate in
            let error: SIMD3<Double> = truthAt[Int((estimate.time * 100).rounded())]!.position - estimate.position
            let scaled: SIMD3<Double> = error / estimate.positionSigma
            return simd_length_squared(scaled)
        }
        let mean = normalised.reduce(0, +) / Double(normalised.count)
        let squares: [Double] = late.map { estimate in simd_length_squared(truthAt[Int((estimate.time * 100).rounded())]!.position - estimate.position) }
        let rms = (squares.reduce(0, +) / Double(late.count)).squareRoot()
        #expect((1...6).contains(mean) && rms < 1, "NEES \(mean), RMS \(rms) m")
    }

    @Test func withoutFixesTheInertialDriftGrows() throws {
        // The same minute on the sensors alone: the biases drift the position a hundred metres and more (190 when this was written),
        // hundreds of times the filtered error.
        let path = truth(seconds: 60)
        let blind = RocketNavigator.track(readings: imu.measure(path, seed: 7), fixes: [], start: path[0], imu: imu, gnss: gnss)
        let drift = simd_length(path[path.count - 1].position - blind.last!.position)
        #expect(drift > 100, "\(drift) m")
    }
}
