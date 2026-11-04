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
}
