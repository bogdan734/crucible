import Foundation
import simd

@testable import CrucibleWorld

/// Roads drawn on the ground's tangent plane near the Nürburgring, in metres east and north of a spot, for the road tests.
enum RoadFixtures {
    typealias Offset = (east: Double, north: Double)

    static func road(_ offsets: [Offset]) -> WorldRoad {
        let (latitude, longitude) = (50.33 * Double.pi / 180, 6.95 * Double.pi / 180)
        let (sinLat, cosLat, sinLon, cosLon) = (sin(latitude), cos(latitude), sin(longitude), cos(longitude))
        let east = SIMD3(-sinLon, cosLon, 0), north = SIMD3(-sinLat * cosLon, -sinLat * sinLon, cosLat)
        let centre = WorldEllipsoid.position(latitude: latitude, longitude: longitude, height: 0)
        let points = offsets.map { offset -> WorldRoad.Point in
            let there = WorldEllipsoid.geodetic(centre + east * offset.east + north * offset.north)
            return WorldRoad.Point(latitude: there.latitude, longitude: there.longitude)
        }
        return WorldRoad(name: nil, surface: .asphalt, points: points)
    }

    /// The same road closed: its first point once more at its end.
    static func loop(_ offsets: [Offset]) -> WorldRoad {
        var closed = road(offsets)
        closed.points.append(closed.points[0])
        return closed
    }

    /// A circle of `radius` m with `corners` corners.
    static func ring(radius: Double, corners: Int) -> [Offset] {
        (0..<corners).map { (index: Int) -> Offset in
            let angle = Double(index) * 2 * .pi / Double(corners)
            return (radius * cos(angle), radius * sin(angle))
        }
    }

    /// Two straights of `straight` m joined by half circles of `radius` m, a point every `spacing` m, the first at the start of the south
    /// straight, running east; `zigzag` m either way of the road on alternate points.
    static func stadium(straight: Double, radius: Double, spacing: Double, zigzag: Double = 0) -> [Offset] {
        let half = straight / 2, arc = Double.pi * radius
        let total = 2 * straight + 2 * arc, count = Int(total / spacing)
        return (0..<count).map { (index: Int) -> Offset in
            var s = Double(index) * total / Double(count)
            let (point, normal): (Offset, Offset)
            if s < straight {
                (point, normal) = ((-half + s, -radius), (0, -1))
            } else if s < straight + arc {
                s -= straight
                let angle = -Double.pi / 2 + s / radius
                (point, normal) = ((half + radius * cos(angle), radius * sin(angle)), (cos(angle), sin(angle)))
            } else if s < 2 * straight + arc {
                s -= straight + arc
                (point, normal) = ((half - s, radius), (0, 1))
            } else {
                s -= 2 * straight + arc
                let angle = Double.pi / 2 + s / radius
                (point, normal) = ((-half + radius * cos(angle), radius * sin(angle)), (cos(angle), sin(angle)))
            }
            let wobble = index % 2 == 0 ? zigzag : -zigzag
            return (point.east + normal.east * wobble, point.north + normal.north * wobble)
        }
    }
}
