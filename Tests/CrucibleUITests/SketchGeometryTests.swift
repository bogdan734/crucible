import CoreGraphics
import CrucibleCAD
import Testing
import simd

@testable import CrucibleUI

/// A square of 20 mm with its corner at the origin and a circle of 3 mm at (30, 10).
@Suite struct SketchGeometryTests {
    /// A quarter of a circle of 10 mm about (50, 0), from (60, 0) up to (50, 10), and the other three quarters of it.
    private let arcs = SketchGeometry([
        .arc(center: [50, 0], start: [60, 0], end: [50, 10]), .arc(center: [50, 0], start: [50, 10], end: [60, 0]),
    ])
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
        #expect(geometry.radius(of: 4) == 3)
        #expect(geometry.radius(of: 0) == nil)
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

    // MARK: Arcs

    @Test func anArcHasItsStartItsEndAndItsCentre() {
        #expect(arcs.position(of: .init(0, 1)) == SIMD2(60, 0))
        #expect(arcs.position(of: .init(0, 2)) == SIMD2(50, 10))
        #expect(arcs.position(of: .init(0, 3)) == SIMD2(50, 0))
        #expect(arcs.position(of: .init(0, 4)) == nil)
        #expect(arcs.points(of: 1) == [.init(1, 1), .init(1, 2), .init(1, 3)])
        #expect(arcs.radius(of: 0) == 10 && arcs.radius(of: 1) == 10)
        #expect(geometry.radius(of: 4) == 3, "a circle still has the radius it was given")
    }

    @Test func anArcRunsCounterClockwiseFromItsStartToItsEnd() throws {
        let quarter = try #require(arcs.arc(0)), rest = try #require(arcs.arc(1))
        #expect(abs(quarter.sweep - .pi / 2) < 1e-9 && abs(rest.sweep - 3 * .pi / 2) < 1e-9, "\(quarter.sweep) \(rest.sweep)")
        #expect(abs(quarter.start) < 1e-9 && abs(rest.start - .pi / 2) < 1e-9)
        let whole = try #require(SketchGeometry([.arc(center: [0, 0], start: [10, 0], end: [10, 0])]).arc(0))
        #expect(abs(whole.sweep - 2 * .pi) < 1e-9, "an arc that ends where it starts is the whole circle")
        #expect(geometry.arc(0) == nil && geometry.arc(4) == nil && arcs.arc(9) == nil, "a line, a circle and nothing are no arcs")
    }

    @Test func anArcIsDrawnAsPointsFromItsStartToItsEnd() {
        let outline = arcs.outline(ofArc: 0)
        #expect(outline.count >= 9)
        #expect(simd_distance(outline[0], SIMD2(60, 0)) < 1e-9 && simd_distance(outline[outline.count - 1], SIMD2(50, 10)) < 1e-9)
        #expect(outline.allSatisfy { abs(simd_distance($0, SIMD2(50, 0)) - 10) < 1e-9 }, "all on the circle")
        #expect(outline.map(\.y) == outline.map(\.y).sorted(), "going up from the start at the right to the end above the centre")
        #expect(arcs.outline(ofArc: 9).isEmpty && geometry.outline(ofArc: 0).isEmpty)
    }

    @Test func anArcReachesPastItsEndsWhereItCrossesAnAxisAndNoFurther() {
        let h = 10 / 2.0.squareRoot()
        let (right, left, up) = (CADValue.number(100 + h), CADValue.number(100 - h), CADValue.number(50 + h))
        // From 45° to 135° about (100, 50): it rises to the top of its circle between its ends and stops short of the right of it.
        let top = SketchGeometry([.arc(center: [100, 50], start: [right, up], end: [left, up])]).bounds
        #expect(abs(top.high.y - 60) < 1e-9, "\(top.high.y)")
        #expect(abs(top.high.x - (100 + h)) < 1e-9, "\(top.high.x)")
        // The quarter reaches 10 up and 10 right of its centre and nothing below the origin, which its circle would.
        let quarter = SketchGeometry([.arc(center: [50, 0], start: [60, 0], end: [50, 10])]).bounds
        #expect(quarter.low == SIMD2(0, 0) && quarter.high == SIMD2(60, 10), "\(quarter)")
        #expect(arcs.bounds.low.y == -10, "and the other three quarters go down to the bottom of the circle")
    }

    @Test func aClickOnAnArcPicksItAndOffItsSpanItIsTheEndsThatCount() {
        let quarter = SketchGeometry([.arc(center: [50, 0], start: [60, 0], end: [50, 10])])
        #expect(quarter.nearestElement(to: [57.5, 7.5], within: 1) == 0, "near the middle of it")
        #expect(quarter.nearestElement(to: [50, -10], within: 1) == nil, "the circle goes on there, the arc does not")
        #expect(quarter.nearestElement(to: [60.5, -0.5], within: 1) == 0, "just past its start, within reach of that end")
        #expect(quarter.nearestElement(to: [50, 0], within: 1) == nil, "the centre is not on the curve")
        #expect(quarter.pick(at: [50.2, 0.1], within: 1) == .init(0, 3), "the centre is a point of it")
        #expect(arcs.nearestElement(to: [50, -10], within: 1) == 1, "the three quarters have that place")
    }
}
