import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// A note keeps clear of what is drawn: the leader of a radius tries the middle of its arc first, then the other ways out of the arc, then
/// the way in, and takes the first that runs into nothing, or the one that runs into least. Made by hand: an arc of 180 degrees with
/// radius 10 round (100, 100) on the paper, pointing right.
@Suite struct CADSheetClearanceTests {
    private let arc = CADDrawing.Arc(centre: [0, 0], radius: 10, middle: 0, span: 180)

    private func line(_ from: SIMD2<Double>, _ to: SIMD2<Double>, _ style: CADSheet.Style = .visible) -> CADSheet.Item { .polyline([from, to], style) }

    private func place(among items: [CADSheet.Item], at centre: SIMD2<Double> = [100, 100]) -> CADSheet.Note {
        CADSheet.place(arc, centre: centre, radius: 10, text: "R10", among: CADSheet.Clearance(items))
    }

    private func degrees(of note: CADSheet.Note, round centre: SIMD2<Double> = [100, 100]) -> Double {
        atan2(note.line[0].y - centre.y, note.line[0].x - centre.x) * 180 / .pi
    }

    @Test func withNothingInTheWayTheLeaderLeavesFromTheMiddleOfTheArcAndRunsOut() {
        let note = place(among: [])
        #expect(simd_distance(note.line[0], [110, 100]) < 1e-9 && note.line[1].x > note.line[0].x, "\(note.line)")
    }

    @Test func aShortWallLevelWithTheMiddleMakesTheLeaderLeanToOneSide() {
        let note = place(among: [line([115, 98], [115, 102])])
        #expect(abs(abs(degrees(of: note)) - 20) < 1e-9 && note.line[1].x > note.line[0].x, "\(note.line)")
    }

    @Test func aTallWallRightOfTheArcSendsTheLeaderInsideIt() {
        let note = place(among: [line([112, 50], [112, 150])])
        #expect(note.line[1].x < note.line[0].x, "from inside the circle the leader runs left: \(note.line)")
    }

    @Test func aTextAlreadyWrittenIsKeptClearOfToo() {
        let other = CADSheet.Item.text("R10", at: [118, 100.8], height: 3.5, anchor: .left)
        let first = place(among: [])
        #expect(CADSheet.Clearance([other]).hits(first) > 0, "the text of the first try would stand on the other")
        let note = place(among: [other])
        #expect(CADSheet.Clearance([other]).hits(note) == 0, "\(note.line)")
    }

    @Test func whenEveryWayIsCrossedTheLeaderTakesTheOneThatCrossesLeast() {
        let walls = [line([112, 50], [112, 150]), line([114, 50], [114, 150]), line([116, 50], [116, 150]), line([96, 50], [96, 150])]
        let clearance = CADSheet.Clearance(walls)
        let note = place(among: walls)
        for candidate in CADSheet.leaders(for: arc, centre: [100, 100], radius: 10, text: "R10") {
            #expect(clearance.hits(note) <= clearance.hits(candidate), "\(note.line) against \(candidate.line)")
        }
        #expect(clearance.hits(note) > 0, "every way is crossed by something")
    }

    @Test func aLeaderStaysInsideTheFrame() {
        let note = place(among: [], at: [280, 100])
        #expect(note.line.map(\.x).max()! <= CADSheet.frameBox.high.x - 2, "an arc at the edge of the sheet: \(note.line)")
        let low = place(among: [], at: [100, 11])
        #expect(low.line.map(\.y).min()! >= CADSheet.frameBox.low.y + 2, "\(low.line)")
    }

    @Test func theLineThatThePointOfTheArrowStandsOnIsNotInTheWay() {
        // The stroke of the arc itself runs through the tip of the arrow.
        #expect(CADSheet.Clearance([line([110, 90], [110, 110])]).hits(place(among: [])) == 0)
    }

    @Test func hatchingAndCentreLinesAreNotInTheWay() {
        let marks = [line([115, 50], [115, 150], .hatch), line([118, 50], [118, 150], .centre)]
        #expect(CADSheet.Clearance(marks).hits(place(among: [])) == 0)
    }

    @Test func twoRadiiAtOneCornerAreNotWrittenOverEachOther() {
        let arcs: [CADDrawing.Arc] = [
            .init(centre: [4, 4], radius: 4, middle: -45, span: 90), .init(centre: [4, 4], radius: 2, middle: -45, span: 90),
        ]
        let result = CADSheet.radii(of: arcs, at: { $0 + [100, 100] }, factor: 1, among: CADSheet.Clearance())
        let boxes = result.items.compactMap { item -> CADSheet.Box? in
            if case .text(let text, let at, let height, let anchor) = item { CADSheet.Box(of: text, at: at, height: height, anchor: anchor) } else { nil }
        }
        #expect(result.written == ["R4", "R2"] && boxes.count == 2 && !boxes[0].overlaps(boxes[1]), "\(result.written) \(boxes)")
    }

    @Test func aLineLyingJustBesideTheLeaderIsInTheWayAsOneThatCrossesIt() {
        // 0.2 mm above the first leader and level with it: no crossing, but the two would be read as one line.
        let beside = [line([111, 100.2], [140, 100.2])]
        let note = place(among: beside)
        #expect(CADSheet.Clearance(beside).hits(note) == 0 && abs(degrees(of: note)) > 1, "\(note.line)")
    }

    @Test func theGapBetweenSegmentsIsNothingWhereTheyCrossTouchOrRunAlongEachOther() {
        #expect(CADSheet.gap([0, 0], [10, 10], [0, 10], [10, 0]) == 0, "cross")
        #expect(CADSheet.gap([0, 0], [10, 0], [10, 0], [10, 5]) == 0, "touch")
        #expect(CADSheet.gap([0, 0], [10, 0], [5, 0], [20, 0]) == 0, "run along each other")
        #expect(abs(CADSheet.gap([0, 0], [10, 0], [0, 1], [10, 1]) - 1) < 1e-12, "parallel, one apart")
        #expect(abs(CADSheet.gap([0, 0], [10, 0], [12, 0], [12, 5]) - 2) < 1e-12, "end to end")
        #expect(abs(CADSheet.gap([0, 0], [10, 0], [5, 3], [5, 7]) - 3) < 1e-12, "end to side")
    }

    @Test func aSegmentCrossesAnotherOnlyWhereTheyMeet() {
        #expect(CADSheet.crossing([0, 0], [10, 10], [0, 10], [10, 0]))
        #expect(!CADSheet.crossing([0, 0], [4, 4], [0, 10], [10, 0]), "they would meet past the end of the first")
        #expect(!CADSheet.crossing([0, 0], [10, 0], [0, 1], [10, 1]), "parallel")
    }
}
