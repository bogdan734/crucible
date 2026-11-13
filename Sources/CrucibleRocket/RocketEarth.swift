import CrucibleWorld
import Foundation
import simd

/// The Earth a flight is flown round.
public enum RocketEarth: Equatable, Sendable {
    /// A sphere of the Earth's mean radius that does not turn, pulling as a point mass, the pad on its equator at 0° E: the Earth of model
    /// rocketry's simulators, OpenRocket's among them.
    case sphere
    /// The WGS 84 ellipsoid turning once a sidereal day, pulling as a point mass with J2, the air turning with it; the pad at geodetic
    /// `latitude` and `longitude`, rad.
    case wgs84(latitude: Double, longitude: Double)
}

/// The flight's view of its Earth. The flight is flown in axes that do not turn, the Earth's own at the start: x through 0° N 0° E, z
/// along the pole. A turning Earth carries the pad, the air and the ground under the flight round z.
struct RocketGround {
    /// rad/s.
    let spin: Double
    let isEllipsoid: Bool
    /// m: the pad in the Earth's axes, and its height above sea level.
    let pad: SIMD3<Double>
    let padHeight: Double
    /// The pad's up, east and north in the Earth's axes.
    let up: SIMD3<Double>, east: SIMD3<Double>, north: SIMD3<Double>

    init(_ earth: RocketEarth, height: Double) {
        switch earth {
        case .sphere:
            (spin, isEllipsoid) = (0, false)
            pad = SIMD3(WorldGravity.radius + height, 0, 0)
            (up, east, north) = (SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 0, 1))
        case .wgs84(let latitude, let longitude):
            (spin, isEllipsoid) = (WorldEllipsoid.rotation, true)
            pad = WorldEllipsoid.position(latitude: latitude, longitude: longitude, height: height)
            (up, east, north) = Self.axes(latitude: latitude, longitude: longitude)
        }
        padHeight = height
    }

    /// Up along the ellipsoid's normal, east and north at geodetic `latitude` and `longitude`, in the Earth's axes.
    static func axes(latitude: Double, longitude: Double) -> (up: SIMD3<Double>, east: SIMD3<Double>, north: SIMD3<Double>) {
        let (sinLat, cosLat, sinLon, cosLon) = (sin(latitude), cos(latitude), sin(longitude), cos(longitude))
        return (SIMD3(cosLat * cosLon, cosLat * sinLon, sinLat), SIMD3(-sinLon, cosLon, 0), SIMD3(-sinLat * cosLon, -sinLat * sinLon, cosLat))
    }

    private func turned(_ vector: SIMD3<Double>, by angle: Double) -> SIMD3<Double> {
        let (c, s) = (cos(angle), sin(angle))
        return SIMD3(c * vector.x - s * vector.y, s * vector.x + c * vector.y, vector.z)
    }

    /// A vector of the flight's axes in the Earth's at `t` s, and back.
    func earthFixed(_ vector: SIMD3<Double>, _ t: Double) -> SIMD3<Double> { turned(vector, by: -spin * t) }
    func inertial(_ vector: SIMD3<Double>, _ t: Double) -> SIMD3<Double> { turned(vector, by: spin * t) }

    /// ω × `vector`: at a point, the velocity the turning Earth gives it, m/s.
    func carried(_ vector: SIMD3<Double>) -> SIMD3<Double> { SIMD3(-spin * vector.y, spin * vector.x, 0) }

    /// m/s² of gravitation at `point`.
    func gravity(_ point: SIMD3<Double>) -> SIMD3<Double> {
        guard isEllipsoid else {
            let distance = simd_length(point)
            return -WorldGravity.parameter * point / (distance * distance * distance)
        }
        return WorldEllipsoid.gravitation(point)
    }

    /// Where `point` is at `t` s: its height above sea level, m, and up, east and north there in the flight's axes.
    func place(_ point: SIMD3<Double>, _ t: Double) -> (height: Double, up: SIMD3<Double>, east: SIMD3<Double>, north: SIMD3<Double>) {
        guard isEllipsoid else {
            let up = simd_normalize(point), east = simd_normalize(simd_cross(SIMD3(0, 0, 1), up))
            return (simd_length(point) - WorldGravity.radius, up, east, simd_cross(up, east))
        }
        let fixed = WorldEllipsoid.geodetic(earthFixed(point, t))
        let local = Self.axes(latitude: fixed.latitude, longitude: fixed.longitude)
        return (fixed.height, inertial(local.up, t), inertial(local.east, t), inertial(local.north, t))
    }
}
