import Foundation
import Testing
import simd

@testable import CrucibleWorld

/// How sharply a road bends, read from its points.
@Suite struct WorldRoadCurvatureTests {
    /// A road through `offsets`, metres east and north of a spot near the Nürburgring on the ground's tangent plane.
    private func road(_ offsets: [(east: Double, north: Double)]) -> WorldRoad {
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

    @Test func aRingBendsAsItsRadiusSays() throws {
        // A ring of 200 m radius drawn with 720 legs: at every point, the loop's first and last among them, the bend is 1 / 200 within 1 %.
        var ring = road((0..<720).map { (index: Int) -> (east: Double, north: Double) in
            let angle = Double(index) * 2 * .pi / 720
            return (200 * cos(angle), 200 * sin(angle))
        })
        ring.points.append(ring.points[0])
        let bends = try ring.curvatures(step: 5, window: 20)
        #expect(ring.isClosed && bends.count == Int(ring.length / 5))
        let worst = bends.map { (bend: Double) -> Double in abs(bend * 200 - 1) }.max() ?? 1
        #expect(worst < 0.01, "off by \(worst)")
    }

    @Test func aStraightRoadDoesNotBend() throws {
        // A kilometre due north: the bends are the Earth's own, 1 / 6.4 million per metre, and the road has a point every 5 m.
        let straight = road([(0, 0), (0, 1000)])
        let bends = try straight.curvatures(step: 5, window: 20)
        #expect(bends.count == Int(straight.length / 5) && bends.count >= 199 && (bends.max() ?? 1) < 1e-6)
    }

    @Test func aWiderWindowSmoothsACorner() throws {
        // A right-angle corner at 100 m: the circle through the road 10 m before it, the corner and the road 10 m after has radius
        // 7.07 m (bend 0.1414), through the points 20 m either side 14.1 m (0.0707). An open road has no bend at its two ends, where a
        // side is missing.
        let corner = road([(-100, 0), (0, 0), (0, 100)])
        let narrow = try corner.curvatures(step: 5, window: 20), wide = try corner.curvatures(step: 5, window: 40)
        #expect(abs(narrow[20] - 0.141421) < 0.001 && abs(wide[20] - 0.070711) < 0.001, "\(narrow[20]) and \(wide[20])")
        #expect(narrow[0] == 0 && narrow[1] == 0 && narrow[narrow.count - 1] == 0 && narrow[narrow.count - 2] == 0)
        #expect(wide[0] == 0 && wide[3] == 0 && wide[wide.count - 1] == 0 && wide[wide.count - 4] == 0 && wide[4] > 0 && wide[wide.count - 5] >= 0)
        // A window no wider than a step still looks a step either side.
        #expect(try corner.curvatures(step: 5, window: 1) == (try corner.curvatures(step: 5, window: 10)))
        #expect(narrow[5] < 1e-6 && narrow[35] < 1e-6, "the straights bend \(narrow[5]) and \(narrow[35])")
    }
}
