import Foundation
import Testing

@testable import CrucibleWorld

/// The Earth as WGS 84 has it: its shape, its normal gravity, and its pull with J2.
@Suite struct WorldEllipsoidTests {
    @Test func normalGravityIsWGS84s() {
        // NIMA TR8350.2: 9.7803253359 m/s² on the equator, 9.8321849378 at the poles. (GRS 80's 9.806199203 at 45° is not WGS 84's:
        // their constants part in the seventh digit, and WGS 84 comes out 1.4e-6 lower there.)
        #expect(abs(WorldEllipsoid.normalGravity(latitude: 0, height: 0) - 9.7803253359) < 1e-6)
        #expect(abs(WorldEllipsoid.normalGravity(latitude: .pi / 2, height: 0) - 9.8321849378) < 1e-6)
        let middle = WorldEllipsoid.normalGravity(latitude: .pi / 4, height: 0)
        #expect(middle > 9.8061 && middle < 9.8063, "\(middle)")
    }

    @Test func gravityFallsWithHeightByTheFreeAirGradient() {
        // A kilometre up at 45° it falls by about 3.086 mm/s² (TR8350.2's second-order height correction).
        let drop = WorldEllipsoid.normalGravity(latitude: .pi / 4, height: 0) - WorldEllipsoid.normalGravity(latitude: .pi / 4, height: 1000)
        #expect((3.08e-3...3.09e-3).contains(drop), "\(drop)")
    }

    @Test func geodeticAndEarthAxesRoundTrip() {
        // Points on the equator, at 45°, near a pole and 400 km up come back to the same latitude, longitude and height.
        for (latitude, longitude, height) in [(0.0, 0.0, 0.0), (0.785398, 1.2, 1500.0), (1.5707, -2.5, 30.0), (-0.6, 3.0, 400_000.0)] {
            let point = WorldEllipsoid.position(latitude: latitude, longitude: longitude, height: height)
            let back = WorldEllipsoid.geodetic(point)
            #expect(abs(back.latitude - latitude) < 1e-11 && abs(back.longitude - longitude) < 1e-11 && abs(back.height - height) < 1e-5, "\(back)")
        }
        // The equator's radius and the poles' are the ellipsoid's.
        #expect(abs(WorldEllipsoid.position(latitude: 0, longitude: 0, height: 0).x - 6_378_137) < 1e-6)
        #expect(abs(WorldEllipsoid.position(latitude: .pi / 2, longitude: 0, height: 0).z - 6_356_752.3142) < 1e-3)
    }

    @Test func theJ2PullAndTheSpinMakeTheNormalGravity() {
        // On the ellipsoid, point mass and J2 less the spin's centrifugal pull give the normal gravity within 1e-5 on the equator and
        // 2e-5 at the poles (5e-6 and 1.2e-5 when this was written): the higher harmonics are what is left.
        let equator = SIMD3(WorldEllipsoid.semiMajorAxis, 0.0, 0.0), pole = SIMD3(0.0, 0.0, WorldEllipsoid.semiMinorAxis)
        let spin = WorldEllipsoid.rotation * WorldEllipsoid.rotation * WorldEllipsoid.semiMajorAxis
        let atEquator = -WorldEllipsoid.gravitation(equator).x - spin, atPole = -WorldEllipsoid.gravitation(pole).z
        #expect(abs(atEquator / 9.7803253359 - 1) < 1e-5 && abs(atPole / 9.8321849378 - 1) < 2e-5, "\(atEquator), \(atPole)")
        // J2 pulls harder over the equator than a point would, and less over the poles.
        let point = { (r: SIMD3<Double>) in WorldEllipsoid.gravitationalParameter / (r * r).sum() }
        #expect(-WorldEllipsoid.gravitation(equator).x > point(equator) && -WorldEllipsoid.gravitation(pole).z < point(pole))
    }
}
