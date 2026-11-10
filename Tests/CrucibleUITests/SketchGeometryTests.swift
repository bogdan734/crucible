import CoreGraphics
import CrucibleCAD
import Testing
import simd

@testable import CrucibleUI

/// A square of 20 mm with its corner at the origin and a circle of 3 mm at (30, 10).
@Suite struct SketchGeometryTests {
    private let geometry = SketchGeometry([
        .line([0, 0], [20, 0]), .line([20, 0], [20, 20]), .line([20, 20], [0, 20]), .line([0, 20], [0, 0]),
        .circle(center: [30, 10], radius: 3),
    ])

    @Test func pointsAreNamedAsTheConstraintsNameThem() {
        #expect(geometry.position(of: .init(1, 1)) == SIMD2(20, 0))
        #expect(geometry.position(of: .init(1, 2)) == SIMD2(20, 20))
        #expect(geometry.position(of: .init(4, 3)) == SIMD2(30, 10))
        #expect(geometry.position(of: .init(-1, 1)) == SIMD2(0, 0), "the origin")
        #expect(geometry.position(of: .init(9, 1)) == nil)
        #expect(geometry.position(of: .init(0, 3)) == nil, "a line has no centre")
        #expect(geometry.points(of: 0) == [.init(0, 1), .init(0, 2)])
        #expect(geometry.points(of: 4) == [.init(4, 3)])
    }

    @Test func measuresLinesAndCircles() {
        #expect(geometry.length(ofLine: 0) == 20)
        #expect(geometry.length(ofLine: 4) == nil)
        #expect(geometry.radius(ofCircle: 4) == 3)
        #expect(geometry.radius(ofCircle: 0) == nil)
    }

    @Test func aClickPicksTheNearestPointWithinReach() {
        let near = geometry.nearestPoint(to: [20.4, 0.3], within: 1)
        #expect(near?.ref == .init(0, 2) || near?.ref == .init(1, 1), "the corner is two ends")
        #expect(near?.position == SIMD2(20, 0))
        #expect(geometry.nearestPoint(to: [0.2, -0.1], within: 1)?.ref == .init(-1, 1), "where the origin and two ends meet, the origin")
        #expect(geometry.nearestPoint(to: [10, 10], within: 1) == nil)
        #expect(geometry.nearestPoint(to: [30.2, 10.1], within: 1)?.ref == .init(4, 3))
    }

    @Test func theOriginCanBePickedAndJoined() {
        let empty = SketchGeometry([])
        #expect(empty.nearestPoint(to: [0.3, 0.1], within: 1)?.ref == .init(-1, 1))
    }

    @Test func theBoundsHoldEveryElementTheCirclesRoomAndTheOrigin() {
        let (low, high) = geometry.bounds
        #expect(low == SIMD2(0, 0) && high == SIMD2(33, 20), "the circle reaches 33 along x; the square 20 up")
        let away = SketchGeometry([.circle(center: [100, 50], radius: 10)]).bounds
        #expect(away.low == SIMD2(0, 0) && away.high == SIMD2(110, 60), "the origin is always in")
        #expect(SketchGeometry([]).bounds.high == SIMD2(0, 0))
    }

    @Test func theViewShowsWholeSketchWithRoomAroundIt() {
        let size = CGSize(width: 556, height: 457)
        let frame = SketchFrame.showing(geometry, size: size)
        let (low, high) = geometry.bounds
        for corner in [low, high, SIMD2(low.x, high.y), SIMD2(high.x, low.y)] {
            let at = frame.location(corner, size: size)
            #expect(at.x > 20 && at.x < size.width - 20 && at.y > 20 && at.y < size.height - 20, "\(corner) lands at \(at)")
        }
        let small = SketchFrame.showing(SketchGeometry([]), size: size)
        #expect(abs(small.pixelsPerUnit - min(size.width, size.height) / 20 * 0.8) < 1e-9, "a sketch under 20 mm is shown as 20 mm")
    }

    @Test func aClickOnACurvePicksItsElement() {
        #expect(geometry.nearestElement(to: [10, 0.4], within: 1) == 0)
        #expect(geometry.nearestElement(to: [19.7, 10], within: 1) == 1)
        #expect(geometry.nearestElement(to: [30, 13.2], within: 1) == 4, "on the circle, not at its centre")
        #expect(geometry.nearestElement(to: [30, 10], within: 1) == nil, "the centre is not on the curve")
        #expect(geometry.nearestElement(to: [10, 10], within: 1) == nil)
    }

    @Test func aPointIsPickedBeforeAnElementAndNothingBeforeNothing() {
        // 0.5 mm from the end of line 0 (20, 0) and 0.4 from the line itself: the end wins.
        #expect(geometry.pick(at: [19.5, 0.4], within: 1) == .init(0, 2))
        #expect(geometry.pick(at: [10, 0.4], within: 1) == .init(0, 0))
        #expect(geometry.pick(at: [10, 10], within: 1) == nil)
    }
}
