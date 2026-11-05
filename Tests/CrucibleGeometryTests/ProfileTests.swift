import Testing
import simd

@testable import CrucibleGeometry

@Suite struct ProfileTests {
    let square: [SIMD2<Double>] = [[0, 0], [1, 0], [1, 1], [0, 1]]

    @Test func dropsRepeatedAndClosingPoints() {
        let messy: [SIMD2<Double>] = [[0, 0], [0, 0], [1, 0], [1, 1], [0, 1], [0, 0]]
        #expect(Profile.prepared(messy, smooth: false) == square)
    }

    @Test func smoothCurvePassesThroughThePoints() {
        let curve = Profile.prepared(square, smooth: true)
        #expect(curve.count == Profile.capacity)
        for point in square { #expect(curve.contains(point)) }
    }

    @Test func resampleSpacesPointsEvenly() {
        let points = Profile.resampled(square, count: 8)
        #expect(points.count == 8)
        for (i, point) in points.enumerated() {
            #expect(simd_distance(point, points[(i + 1) % 8]) - 0.5 < 1e-12)
        }
        #expect(points[1] == [0.5, 0])
    }

    @Test func aRegularPolygonStaysOnItsCircle() {
        let around: SIMD2<Double> = [0.12, -0.05]
        let points = Profile.regularPolygon(center: around, sides: 48, circumradius: 0.03, rotation: 0)
        #expect(points.count == 48 && simd_distance(points[0], [0.15, -0.05]) < 1e-12)
        for point in points { #expect(abs(simd_distance(point, around) - 0.03) < 1e-12) }
    }

    @Test func theAreaOfA48GonIsThatOfTheCircleWithinHalfAPercent() {
        let points = Profile.regularPolygon(center: [0, 0], sides: 48, circumradius: 0.03, rotation: 0)
        var twice = 0.0
        for (i, a) in points.enumerated() {
            let b = points[(i + 1) % points.count]
            twice += a.x * b.y - b.x * a.y
        }
        let area = twice / 2
        #expect(abs(area / (Double.pi * 0.03 * 0.03) - 1) < 0.005)
    }
}
