import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// How a stroke of the engine's reply is read: a run of points that goes once round a circle is a circle, however the engine described it.
/// The replies are made by hand, so that none of this needs FreeCAD.
@Suite struct CADDrawingReplyTests {
    /// `count` points on the circle of `radius` about `centre`, the first at `turn` radians, the last the first again; `squash` flattens it.
    /// `wobble` is how far the radius strays, in mm, as a spline that only nearly is a circle does.
    private func loop(
        _ count: Int, radius: Double, centre: SIMD2<Double> = [0, 0], turn: Double = 0, squash: Double = 1, wobble: Double = 0
    ) -> [[Double]] {
        (0...count).map { index in
            let angle = turn + 2 * .pi * Double(index % count) / Double(count)
            let reach = radius + wobble * sin(7 * angle)
            return [centre.x + reach * cos(angle), centre.y + squash * reach * sin(angle)]
        }
    }

    @Test func aRunOfPointsOnceRoundACircleIsACircle() throws {
        for (count, radius, centre) in [(24, 10.0, SIMD2(0.0, 0.0)), (53, 25.0, SIMD2(-40.0, 12.5)), (9, 0.5, SIMD2(300.0, 200.0))] {
            let stroke = try CADEngine.stroke(loop(count, radius: radius, centre: centre, turn: 0.4))
            guard case .circle(let found, let size) = stroke else {
                Issue.record("\(count) points of radius \(radius) came out as \(stroke)")
                continue
            }
            #expect(simd_distance(found, centre) < 1e-6 && abs(size - radius) < 1e-6, "\(found) \(size)")
        }
    }

    @Test func aSplineThatLeavesTheCircleByAFewTenThousandthsIsStillACircle() throws {
        // A loft's belly measured in the engine is 25.00018 where it is drawn as 25: it wanders by that much round the circle.
        guard case .circle(_, let size) = try CADEngine.stroke(loop(85, radius: 25, wobble: 2e-4)) else {
            Issue.record("a spline 0.0002 off round came out as a run of points")
            return
        }
        #expect(abs(size - 25) < 1e-3, "\(size)")
    }

    @Test func aClosedRunThatIsNotRoundStaysARunOfPoints() throws {
        // An ellipse a tenth flat, and one a thousandth flat, 0.01 mm off round at a radius of 10: both leave the circle through three of
        // their points by more than a thousandth of a millimetre.
        for squash in [0.9, 0.999] {
            if case .circle = try CADEngine.stroke(loop(40, radius: 10, squash: squash)) { Issue.record("an ellipse flat by \(1 - squash) is no circle") }
        }
        // The six corners of a hexagon, back to the first: too few points to tell a circle from a polygon.
        if case .circle = try CADEngine.stroke(loop(6, radius: 10)) { Issue.record("a hexagon is no circle") }
    }

    @Test func anOpenRunIsNoCircleHoweverRoundItIs() throws {
        // Seven eighths of a circle, not closed: an arc, written by its radius where it is one, never a hole.
        let arc = Array(loop(40, radius: 10).prefix(36))
        if case .circle = try CADEngine.stroke(arc) { Issue.record("an open run of points is no circle") }
    }

    @Test func aTwoPointLineAndAnExactCircleAreReadAsBefore() throws {
        #expect(try CADEngine.stroke([[0.0, 0.0], [5.0, 0.0]]) == .line([[0, 0], [5, 0]]))
        #expect(try CADEngine.stroke(["c": [1.0, 2.0], "r": 3.0]) == .circle(centre: [1, 2], radius: 3))
    }
}
