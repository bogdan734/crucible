import CrucibleWorld
import Foundation
import simd

/// Where the flight's round Earth puts `position`: latitude and longitude round its centre, rad, height above its radius, m. The flight's
/// axes have x through 0° N 0° E, y through 0° N 90° E and z through the north pole.
private func place(_ position: SIMD3<Double>) -> (latitude: Double, longitude: Double, height: Double) {
    let radius = simd_length(position)
    return (asin(position.z / radius), atan2(position.y, position.x), radius - WorldGravity.radius)
}

/// A three-axis magnetometer on the body: the Earth's main field by the World Magnetic Model 2025 where the body is, in the decimal `year`,
/// on the body's axes, nT, with white noise on every reading (σ) and a bias drawn once (σ) that stays for the flight.
public struct RocketMagnetometer: Equatable, Sendable {
    public var year: Double
    public var noise: Double
    public var bias: Double

    public init(year: Double, noise: Double, bias: Double) {
        self.year = year
        self.noise = noise
        self.bias = bias
    }

    public struct Reading: Equatable, Sendable {
        public var time: Double
        /// nT on the body's axes.
        public var field: SIMD3<Double>
    }

    /// Its readings of `truth`, the same for the same `seed`.
    public func measure(_ truth: [RocketTruth], seed: UInt64) throws(WorldMagnetism.Problem) -> [Reading] {
        var noise = RocketNoise(seed: seed)
        let offset = noise.vector(bias)
        var readings: [Reading] = []
        for moment in truth {
            let where_ = place(moment.position)
            let field = try WorldMagnetism.wmm2025.field(latitude: where_.latitude, longitude: where_.longitude, height: where_.height, year: year)
            let (sinLat, cosLat, sinLon, cosLon) = (sin(where_.latitude), cos(where_.latitude), sin(where_.longitude), cos(where_.longitude))
            let north = SIMD3(-sinLat * cosLon, -sinLat * sinLon, cosLat), east = SIMD3(-sinLon, cosLon, 0), down = SIMD3(-cosLat * cosLon, -cosLat * sinLon, -sinLat)
            let around = north * field.north + east * field.east + down * field.down
            readings.append(Reading(time: moment.time, field: moment.attitude.inverse.act(around) + offset + noise.vector(self.noise)))
        }
        return readings
    }
}

/// A barometer: the standard atmosphere's pressure at the body's height, Pa, with white noise on every reading (σ) and a bias drawn
/// once (σ).
public struct RocketBarometer: Equatable, Sendable {
    public var noise: Double
    public var bias: Double

    public init(noise: Double, bias: Double) {
        self.noise = noise
        self.bias = bias
    }

    public struct Reading: Equatable, Sendable {
        public var time: Double
        /// Pa.
        public var pressure: Double
    }

    /// Its readings of `truth`, the same for the same `seed`.
    public func measure(_ truth: [RocketTruth], seed: UInt64) -> [Reading] {
        var noise = RocketNoise(seed: seed)
        let offset = noise.gaussian(bias)
        return truth.map { moment in
            Reading(time: moment.time, pressure: WorldAtmosphere.standard.at(place(moment.position).height).pressure + offset + noise.gaussian(self.noise))
        }
    }
}
