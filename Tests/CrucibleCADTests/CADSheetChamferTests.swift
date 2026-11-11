import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// A corner of a view cut off at 45°, where a horizontal and a vertical edge run away from it: written "2×45°", once for each size with
/// the count, by a leader from the middle of the cut out toward the corner that is gone. Drawings are made by hand, as in
/// `CADSheetTests`: a plate 100 × 50 × 6 mm, seen from the front as 100 × 6.
@Suite struct CADSheetChamferTests {
    private func line(_ points: SIMD2<Double>...) -> CADDrawing.Stroke { .line(points) }

    /// The front view of the plate as the engine draws it with the top corners cut by `left` and `right` (nothing for 0): every edge its
    /// own line of two points, the cuts too.
    private func front(left: Double = 0, right: Double = 0) -> CADDrawing.View {
        var strokes: [CADDrawing.Stroke] = [
            line([0, 0], [100, 0]), line([100, 0], [100, 6 - right]), line([100 - right, 6], [left, 6]), line([0, 6 - left], [0, 0]),
        ]
        if right > 0 { strokes.append(line([100, 6 - right], [100 - right, 6])) }
        if left > 0 { strokes.append(line([left, 6], [0, 6 - left])) }
        return .init(side: .front, visible: strokes, smooth: [], hidden: [])
    }

    private func sheet(front: CADDrawing.View, left: CADDrawing.View? = nil) throws -> CADSheet {
        var drawing = SheetFixtures.block(100, 50, 6)
        drawing.views[drawing.views.firstIndex { $0.side == .front }!] = front
        if let left { drawing.views[drawing.views.firstIndex { $0.side == .left }!] = left }
        return try CADSheet(drawing, title: "plate", date: SheetFixtures.day)
    }

    private func leaders(_ sheet: CADSheet) -> [[SIMD2<Double>]] {
        sheet.items.compactMap { item in
            if case .polyline(let points, .dimension) = item, points.count == 3 { points } else { nil }
        }
    }

    @Test func aCornerCutAt45DegreesIsWrittenWithItsLegAndALeaderFromTheMiddleOfTheCut() throws {
        let cut = try sheet(front: front(right: 2))
        #expect(cut.dimensions == ["100", "6", "50", "2×45°"], "\(cut.dimensions)")
        let placed = try #require(cut.placements.first { $0.side == .front })
        let middle = placed.low + SIMD2<Double>(99, 5) * cut.scale.factor
        #expect(leaders(cut).contains { simd_distance($0[0], middle) < 1e-9 }, "no leader from \(middle): \(leaders(cut))")
    }

    @Test func theLeaderRunsOutTowardTheCornerThatIsGone() throws {
        // The cut at the upper right takes the corner (100, 6): from the middle (99, 5) that is up and to the right.
        let cut = try sheet(front: front(right: 2))
        let placed = try #require(cut.placements.first { $0.side == .front })
        let start = placed.low + SIMD2<Double>(99, 5) * cut.scale.factor
        let leader = try #require(leaders(cut).first { simd_distance($0[0], start) < 1e-9 })
        let way = leader[1] - leader[0]
        #expect(way.x > 0 && way.y > 0, "toward the missing corner: \(way)")
    }

    @Test func twoCutsOfOneSizeAreOneNoteWithTheirCount() throws {
        let both = try sheet(front: front(left: 2, right: 2))
        #expect(both.dimensions == ["100", "6", "50", "2× 2×45°"], "\(both.dimensions)")
    }

    @Test func cutsOfDifferentSizesAreWrittenLargestFirst() throws {
        let mixed = try sheet(front: front(left: 1, right: 2.5))
        #expect(mixed.dimensions == ["100", "6", "50", "2.5×45°", "1×45°"], "\(mixed.dimensions)")
    }

    @Test func aDiagonalThatMeetsABeamAndAColumnRunningTowardItsCornerIsATriangleAndNotACut() throws {
        // A right triangle of 30: its long side joins a horizontal and a vertical edge, but both run to the corner it would cut.
        let triangle = CADDrawing.View(
            side: .front, visible: [line([0, 0], [30, 0]), line([30, 0], [0, 30]), line([0, 30], [0, 0])], smooth: [], hidden: [])
        let plain = try sheet(front: triangle)
        #expect(plain.dimensions == ["30", "30", "50"], "\(plain.dimensions)")
    }

    @Test func aDiagonalWhoseHorizontalOrVerticalEdgeRunsOnToTheCornerIsNotACut() throws {
        // The diagonal from (30, 0) to (0, 30) would cut the corner (0, 0). With the vertical edge running down to that corner and the
        // horizontal one away from it, or the other way round, the edges are not those of a corner that is cut off.
        let verticalToIt = CADDrawing.View(
            side: .front, visible: [line([100, 0], [30, 0]), line([30, 0], [0, 30]), line([0, 30], [0, 0])], smooth: [], hidden: [])
        let horizontalToIt = CADDrawing.View(
            side: .front, visible: [line([0, 0], [30, 0]), line([30, 0], [0, 30]), line([0, 30], [0, 100])], smooth: [], hidden: [])
        for hook in [verticalToIt, horizontalToIt] {
            let sheet = try sheet(front: hook)
            #expect(!sheet.dimensions.contains { $0.contains("×45°") }, "\(sheet.dimensions)")
        }
    }

    @Test func aDiamondHasNoCutBecauseItsEdgesAreNeitherHorizontalNorVertical() throws {
        let diamond = CADDrawing.View(
            side: .front, visible: [line([20, 0], [40, 20]), line([40, 20], [20, 40]), line([20, 40], [0, 20]), line([0, 20], [20, 0])], smooth: [], hidden: [])
        let rhombus = try sheet(front: diamond)
        #expect(!rhombus.dimensions.contains { $0.contains("×45°") }, "\(rhombus.dimensions)")
    }

    @Test func aCutWithUnequalLegsIsNotWrittenAs45Degrees() throws {
        var view = front()
        view.visible = [
            line([0, 0], [100, 0]), line([100, 0], [100, 6]), line([100, 6], [2, 6]), line([2, 6], [0, 5]), line([0, 5], [0, 0]),
        ]
        let slanted = try sheet(front: view)
        #expect(!slanted.dimensions.contains { $0.contains("×45°") }, "\(slanted.dimensions)")
    }

    @Test func aCutTooSmallToSeeIsLeftOut() throws {
        let tiny = try sheet(front: front(right: 0.05))
        #expect(tiny.dimensions == ["100", "6", "50"], "\(tiny.dimensions)")
    }

    @Test func theSameCutSeenInTwoViewsIsWrittenOnce() throws {
        // The left view of the plate shows its top edge at the back cut by the same 2 mm.
        let side = CADDrawing.View(
            side: .left,
            visible: [line([-50, 0], [0, 0]), line([0, 0], [0, 4]), line([0, 4], [-2, 6]), line([-2, 6], [-50, 6]), line([-50, 6], [-50, 0])],
            smooth: [], hidden: [])
        let both = try sheet(front: front(right: 2), left: side)
        #expect(both.dimensions.filter { $0.contains("×45°") } == ["2×45°"], "\(both.dimensions)")
    }
}
