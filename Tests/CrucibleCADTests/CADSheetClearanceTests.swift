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
        #expect(CADSheet.Clearance([other]).cost(of: first) > 0, "the text of the first try would stand on the other")
        let note = place(among: [other])
        #expect(CADSheet.Clearance([other]).cost(of: note) == 0, "\(note.line)")
    }

    @Test func whenEveryWayIsCrossedTheLeaderTakesTheOneThatCrossesLeast() {
        let walls = [line([112, 50], [112, 150]), line([114, 50], [114, 150]), line([116, 50], [116, 150]), line([96, 50], [96, 150])]
        let clearance = CADSheet.Clearance(walls)
        let note = place(among: walls)
        for candidate in CADSheet.leaders(for: arc, centre: [100, 100], radius: 10, text: "R10") {
            #expect(clearance.cost(of: note) <= clearance.cost(of: candidate), "\(note.line) against \(candidate.line)")
        }
        #expect(clearance.cost(of: note) > 0, "every way is crossed by something")
    }

    @Test func aLeaderStaysInsideTheFrame() {
        let note = place(among: [], at: [280, 100])
        #expect(note.line.map(\.x).max()! <= CADSheet.Paper.a4.frameBox.high.x - 2, "an arc at the edge of the sheet: \(note.line)")
        let low = place(among: [], at: [100, 11])
        #expect(low.line.map(\.y).min()! >= CADSheet.Paper.a4.frameBox.low.y + 2, "\(low.line)")
    }

    @Test func theLineThatThePointOfTheArrowStandsOnIsNotInTheWay() {
        // The stroke of the arc itself runs through the tip of the arrow.
        #expect(CADSheet.Clearance([line([110, 90], [110, 110])]).cost(of: place(among: [])) == 0)
    }

    @Test func hatchingAndACentreLineAcrossTheLeaderAreNotInTheWay() {
        let marks = [line([115, 50], [115, 150], .hatch), line([113, 50], [113, 150], .centre)]
        #expect(CADSheet.Clearance(marks).cost(of: place(among: [])) == 0)
    }

    private func note(leader: [SIMD2<Double>], text: CADSheet.Box = .init(low: [30, 30], high: [33, 33])) -> CADSheet.Note {
        CADSheet.Note(items: [], line: leader, text: text)
    }

    @Test func whatHurtsMostIsATextOnALineThenALeaderAlongOneThenALeaderAcrossOne() {
        let wall = CADSheet.Clearance([line([113.5, 90], [113.5, 110])])
        let across = wall.cost(of: note(leader: [[110, 100], [117, 100]]))
        let along = CADSheet.Clearance([line([105, 100.2], [125, 100.2])]).cost(of: note(leader: [[110, 100], [117, 100]]))
        let over = wall.cost(of: note(leader: [[150, 150], [151, 150]], text: .init(low: [112, 100], high: [115, 103])))
        #expect(0 < across && across < along && along < over, "across \(across), along \(along), over \(over)")
    }

    @Test func aCentreLineCostsALittleWhereATextIsWrittenOverItOrALeaderRunsAlongItAndNothingWhereALeaderCutsIt() {
        let cutting = CADSheet.Clearance([line([113.5, 90], [113.5, 110], .centre)]).cost(of: note(leader: [[110, 100], [117, 100]]))
        let along = CADSheet.Clearance([line([105, 100.2], [125, 100.2], .centre)]).cost(of: note(leader: [[110, 100], [117, 100]]))
        let over = CADSheet.Clearance([line([113.5, 90], [113.5, 110], .centre)]).cost(of: note(leader: [[150, 150], [151, 150]], text: .init(low: [112, 100], high: [115, 103])))
        let wall = CADSheet.Clearance([line([113.5, 90], [113.5, 110])]).cost(of: note(leader: [[110, 100], [117, 100]]))
        #expect(cutting == 0 && 0 < along && 0 < over && max(along, over) < wall + 10, "cutting \(cutting), along \(along), over \(over)")
        #expect(along < CADSheet.Clearance([line([105, 100.2], [125, 100.2])]).cost(of: note(leader: [[110, 100], [117, 100]])), "less than a line along it")
    }

    @Test func aLeaderThatLeansAcrossALineAtAFewDegreesIsAlongIt() {
        // A line through (100, 100) crossing the leader at 10 degrees is no crossing to the eye, one at 30 degrees is.
        func cost(_ degrees: Double) -> Int {
            let turn = degrees * Double.pi / 180
            let reach = 10 * SIMD2(cos(turn), sin(turn))
            let wall = CADSheet.Clearance([line(SIMD2<Double>(100, 100) - reach, SIMD2<Double>(100, 100) + reach)])
            return wall.cost(of: note(leader: [[95, 100], [110, 100]]))
        }
        #expect(cost(10) > cost(30) && cost(30) > 0, "\(cost(10)) against \(cost(30))")
    }

    private func inward(_ note: CADSheet.Note, of centre: SIMD2<Double>) -> Bool {
        simd_distance(note.line[1], centre) < simd_distance(note.line[0], centre)
    }

    @Test func theLeadersOfACircleRunLongerAndLongerAndInsideOnlyWhereThereIsRoom() {
        let ways = CADSheet.leaders(from: [100, 100], radius: 10, angles: [0, 90], text: "Ø20")
        let lengths = ways.map { simd_distance($0.line[0], $0.line[1]) }
        // Out and in at 7 (the circle is 10 in radius), out only at 14 and at 21.
        #expect(lengths.map { $0.rounded() } == [7, 7, 7, 7, 14, 14, 21, 21], "\(lengths)")
        #expect(ways.map { inward($0, of: [100, 100]) } == [false, false, true, true, false, false, false, false])
        let arcs = CADSheet.leaders(for: arc, centre: [100, 100], radius: 4, text: "R4")
        #expect(arcs.count == 3 * 2 * 9 && arcs.contains { inward($0, of: [100, 100]) }, "an arc's circle is not drawn, so its inside is free: \(arcs.count)")
    }

    @Test func aLongerLeaderGetsItsTextOutOfWhatSurroundsTheCircle() {
        // A hole 2 in radius inside a ring 10 in radius: at 7 the elbow is inside the ring and the text runs out through it, at 14 only
        // the leader crosses it.
        let ring = CADSheet.Clearance([.circle(centre: [100, 100], radius: 10, .visible)])
        let note = CADSheet.place(CADSheet.leaders(from: [100, 100], radius: 2, angles: CADSheet.directions(nearest: 45), text: "Ø4"), among: ring)
        #expect(abs(simd_distance(note.line[0], note.line[1]) - 14) < 1e-9 && ring.cost(of: note) == 1, "\(note.line) \(ring.cost(of: note))")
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
        #expect(CADSheet.Clearance(beside).cost(of: note) == 0 && abs(degrees(of: note)) > 1, "\(note.line)")
    }

    @Test func theGapBetweenSegmentsIsNothingWhereTheyCrossTouchOrRunAlongEachOther() {
        #expect(CADSheet.gap([0, 0], [10, 10], [0, 10], [10, 0]) == 0, "cross")
        #expect(CADSheet.gap([0, 0], [10, 0], [10, 0], [10, 5]) == 0, "touch")
        #expect(CADSheet.gap([0, 0], [10, 0], [5, 0], [20, 0]) == 0, "run along each other")
        #expect(abs(CADSheet.gap([0, 0], [10, 0], [0, 1], [10, 1]) - 1) < 1e-12, "parallel, one apart")
        #expect(abs(CADSheet.gap([0, 0], [10, 0], [12, 0], [12, 5]) - 2) < 1e-12, "end to end")
        #expect(abs(CADSheet.gap([0, 0], [10, 0], [5, 3], [5, 7]) - 3) < 1e-12, "end to side")
    }

    @Test func theSizesOfACircleAndOfTheHolesOnItKeepApart() {
        // A disc 60 across with a ring of six holes of 4 on it, in paper mm: the disc and the holes would both leave up and to the right.
        var circles: [CADSheet.Round] = [([50, 50], 30)]
        for index in 0..<6 {
            let angle = Double(index) * .pi / 3
            circles.append(([50 + 22.5 * cos(angle), 50 + 22.5 * sin(angle)], 2))
        }
        let sizes = CADSheet.holeSizes(circles, threads: [], at: { $0 }, factor: 1, among: CADSheet.Clearance())
        let boxes = sizes.items.compactMap { item -> CADSheet.Box? in
            if case .text(let text, let at, let height, let anchor) = item { CADSheet.Box(of: text, at: at, height: height, anchor: anchor) } else { nil }
        }
        #expect(sizes.written == ["Ø60", "6× Ø4", "Ø45"] && boxes.count == 3, "\(sizes.written)")
        for (index, first) in boxes.enumerated() {
            for second in boxes[(index + 1)...] { #expect(!first.overlaps(second), "\(first) \(second)") }
        }
        // The leader of the ring of holes leaves it between two holes, which stand at 0, 60, 120 degrees and so on.
        let ring = sizes.items.compactMap { item -> [SIMD2<Double>]? in
            if case .polyline(let points, .dimension) = item, points.count == 3, abs(simd_distance(points[0], [50, 50]) - 22.5) < 1e-9 { points } else { nil }
        }
        let angle = ring.first.map { atan2($0[0].y - 50, $0[0].x - 50) * 180 / .pi } ?? 0
        #expect(ring.count == 1 && abs(abs((angle + 360).truncatingRemainder(dividingBy: 60)) - 30) < 1e-6, "\(ring) \(angle)")
    }

    @Test func noSizeIsWrittenOverTheCircleTheHolesStandOn() {
        // A flange on the paper: a rim of 48, a bore of 20 and six holes of 8 on a circle of 35, all round (100, 100). The rim shuts the
        // way out between the holes; inside it the circle of the holes is the line that a text could stand on.
        var circles: [CADSheet.Round] = [([100, 100], 48), ([100, 100], 20)]
        for index in 0..<6 {
            let angle = Double(index) * .pi / 3
            circles.append(([100 + 35 * cos(angle), 100 + 35 * sin(angle)], 4))
        }
        let drawn = CADSheet.Clearance(circles.prefix(2).map { .circle(centre: $0.centre, radius: $0.radius, .visible) })
        let sizes = CADSheet.holeSizes(circles, threads: [], at: { $0 }, factor: 1, among: drawn)
        #expect(sizes.written == ["Ø96", "Ø40", "6× Ø8", "Ø70"], "\(sizes.written)")
        for item in sizes.items {
            guard case .text(let text, let at, let height, let anchor) = item else { continue }
            let box = CADSheet.Box(of: text, at: at, height: height, anchor: anchor)
            let nearest = SIMD2(min(max(100, box.low.x), box.high.x), min(max(100, box.low.y), box.high.y))
            let farthest = [box.low, box.high, SIMD2(box.low.x, box.high.y), SIMD2(box.high.x, box.low.y)].map { simd_distance($0, [100, 100]) }.max()!
            #expect(!(simd_distance(nearest, [100, 100]) <= 35 && 35 <= farthest), "\(text) stands on the circle of the holes: \(box)")
        }
    }

    @Test func theDirectionsRoundACircleStartAtTheOneAskedForAndGoOutToBothSides() {
        let angles = CADSheet.directions(nearest: 45)
        #expect(angles.count == 24 && angles[0] == 45 && angles[1] == 60 && angles[2] == 30 && angles.last == 225, "\(angles)")
        #expect(Set(angles.map { Int($0 + 360) % 360 }).count == 24, "no direction twice")
    }

    @Test func aLeaderOfABigCircleGoesInsideItWhenEveryWayOutIsCrossed() {
        // A ring 30 in radius round a circle of 22.5: a leader out of the circle runs through the ring, one into it runs clear.
        let ring = CADSheet.Clearance([.circle(centre: [100, 100], radius: 30, .visible)])
        let angles = CADSheet.directions(nearest: -45)
        let ways = CADSheet.leaders(from: [100, 100], radius: 22.5, angles: angles, text: "Ø45")
        #expect(ways.count == 6 * angles.count, "out and in, at each of the three lengths")
        let small = CADSheet.leaders(from: [100, 100], radius: 2, angles: angles, text: "Ø4")
        #expect(small.count == 3 * angles.count && !small.contains { inward($0, of: [100, 100]) }, "a small circle has no room inside")
        let note = CADSheet.place(ways, among: ring)
        #expect(ring.cost(of: note) == 0 && simd_distance(note.line[1], [100, 100]) < 22.5, "\(note.line)")
    }

    @Test func aBigCircleIsKeptClearOfToItsTrueEdge() {
        // 0.3 mm outside a circle 30 in radius, in the middle of a side of its polygon: a polygon of sixteen sides lies 0.5 inside there.
        let angle = 5.625 * Double.pi / 180
        let outward = SIMD2(cos(angle), sin(angle)), along = SIMD2(-sin(angle), cos(angle))
        let near = SIMD2<Double>(100, 100) + outward * 30.3
        let note = CADSheet.Note(items: [], line: [near - along, near + along], text: CADSheet.Box(low: [20, 20], high: [21, 21]))
        #expect(CADSheet.Clearance([.circle(centre: [100, 100], radius: 30, .visible)]).cost(of: note) > 0)
    }

    @Test func aLeaderThatRunsStraightUpOrDownHasItsTextOnTheRight() {
        for angle in [90.0, 270, 270 - 1e-13, 90 + 1e-13] {
            let note = CADSheet.note(from: [100, 100], radius: 10, angle: angle, text: "Ø20")
            #expect(note.text.low.x > note.line[1].x, "\(angle): \(note.line) \(note.text)")
        }
    }

    @Test func aSegmentCrossesAnotherOnlyWhereTheyMeet() {
        #expect(CADSheet.crossing([0, 0], [10, 10], [0, 10], [10, 0]))
        #expect(!CADSheet.crossing([0, 0], [4, 4], [0, 10], [10, 0]), "they would meet past the end of the first")
        #expect(!CADSheet.crossing([0, 0], [10, 0], [0, 1], [10, 1]), "parallel")
    }
}
