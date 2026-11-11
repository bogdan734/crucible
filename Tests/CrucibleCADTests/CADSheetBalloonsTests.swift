import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// The balloons of an assembly's isometric view: a circle with the number of a line of the bill and a leader to a point of a part on
/// that line. Drawings are made by hand, as in `CADSheetPartsListTests`: a block 100 × 50 × 40 mm whose isometric view is a box 105 mm
/// wide with its corner at (0, -3), and the places where parts show in it.
@Suite struct CADSheetBalloonsTests {
    private typealias Line = CADDrawing.BillLine
    private static let radius = 3.5

    private func bill(_ count: Int) -> [Line] { (1...count).map { Line(name: "Part \($0)", count: 1, material: "steel", mass: 0.01) } }

    /// The block with `bill` and the points that parts show at in its isometric view, item by item. A `busy` view is ruled in squares of
    /// 5 mm all over, so that no place in it is clear.
    private func sheet(_ bill: [Line], anchors: [Int: [SIMD2<Double>]], busy: Bool = false) throws -> CADSheet {
        var drawing = SheetFixtures.block(100, 50, 40)
        let iso = try #require(drawing.views.firstIndex { $0.side == .iso })
        if busy {
            let across = stride(from: -3.0, through: 100, by: 5).map { CADDrawing.Stroke.line([[0, $0], [105, $0]]) }
            let up = stride(from: 0.0, through: 105, by: 5).map { CADDrawing.Stroke.line([[$0, -3], [$0, 100]]) }
            drawing.views[iso].visible += across + up
        }
        drawing.views[iso].anchors = anchors.keys.sorted().map { CADDrawing.Anchor(item: $0, points: anchors[$0] ?? []) }
        drawing.bill = bill
        return try SheetFixtures.sheet(drawing, title: "gearbox")
    }

    /// Where a point of the isometric view stands on the paper.
    private func paper(_ point: SIMD2<Double>, in sheet: CADSheet) throws -> SIMD2<Double> {
        let iso = try #require(sheet.placements.first { $0.side == .iso })
        let factor = (iso.high.x - iso.low.x) / (0.7 * 150)
        return iso.low + (point - [0, -3]) * factor
    }

    /// The balloons: the centre of each circle that has the radius of one, and the number written in it.
    private func balloons(_ sheet: CADSheet) -> [(centre: SIMD2<Double>, number: String)] { balloons(in: sheet.items) }

    private func balloons(in items: [CADSheet.Item]) -> [(centre: SIMD2<Double>, number: String)] {
        items.compactMap { item -> (SIMD2<Double>, String)? in
            guard case .circle(let centre, let radius, .dimension) = item, abs(radius - Self.radius) < 1e-9 else { return nil }
            let numbers = items.compactMap { other -> String? in
                if case .text(let text, let at, _, .centre) = other, abs(at.x - centre.x) < 1e-9, abs(at.y - (centre.y - 1.75)) < 1e-9 { text } else { nil }
            }
            return numbers.count == 1 ? (centre, numbers[0]) : nil
        }
    }

    /// The leaders that end on the circle at `centre`: from where they start.
    private func leaders(to centre: SIMD2<Double>, in sheet: CADSheet) -> [[SIMD2<Double>]] {
        sheet.items.compactMap { item in
            if case .polyline(let points, .dimension) = item, points.count == 2, abs(simd_distance(points[1], centre) - Self.radius) < 1e-9 { points } else { nil }
        }
    }

    private let both: [Int: [SIMD2<Double>]] = [1: [[0, 20], [0, 30]], 2: [[105, 30], [105, 40]]]

    @Test func eachLineThatShowsGetsABalloonWithItsNumberAndALeaderToOneOfItsPoints() throws {
        let drawn = try sheet(bill(2), anchors: both)
        let found = balloons(drawn)
        #expect(found.map(\.number).sorted() == ["1", "2"], "\(found)")
        for balloon in found {
            let item = try #require(Int(balloon.number))
            let starts = try both[item, default: []].map { try paper($0, in: drawn) }
            let leader = try #require(leaders(to: balloon.centre, in: drawn).first, "no leader reaches balloon \(item)")
            #expect(starts.contains { simd_distance($0, leader[0]) < 1e-6 }, "the leader of \(item) starts at \(leader[0]), not at a point of the part: \(starts)")
            let dot = drawn.items.contains { if case .circle(let at, let radius, .dimension) = $0 { simd_distance(at, leader[0]) < 1e-9 && radius < 1 } else { false } }
            #expect(dot, "the leader of \(item) has no dot where it starts")
            // Beside the view there is room at the nearest reach: a leader of 2 mm.
            #expect(simd_distance(leader[0], balloon.centre) <= Self.radius + 2 + 1e-9, "the balloon of \(item) is not the nearest place: \(balloon.centre) from \(leader[0])")
        }
    }

    @Test func aBalloonStandsInTheMarginOfAViewThatHasNoClearPlace() throws {
        let drawn = try sheet(bill(2), anchors: both, busy: true)
        let iso = try #require(drawn.placements.first { $0.side == .iso })
        let found = balloons(drawn)
        #expect(found.count == 2, "\(found)")
        for balloon in found {
            let c = balloon.centre
            let outside = c.x <= iso.low.x - Self.radius || c.x >= iso.high.x + Self.radius || c.y <= iso.low.y - Self.radius || c.y >= iso.high.y + Self.radius
            #expect(outside, "balloon \(balloon.number) stands on the ruling of the view: \(c) against \(iso)")
            // Within the margin the view keeps round itself, and at the nearest reach of it: a leader of 2 mm.
            #expect(c.x >= iso.low.x - CADSheet.balloonMargin && c.x <= iso.high.x + CADSheet.balloonMargin, "balloon \(balloon.number) at \(c)")
            let leader = try #require(leaders(to: c, in: drawn).first)
            #expect(simd_distance(leader[0], c) <= Self.radius + 2 + 1e-9, "balloon \(balloon.number) is not at the nearest clear place: \(c) from \(leader[0])")
        }
    }

    @Test func aBalloonKeepsOffTheCaptionUnderTheView() throws {
        // A part that shows 12 mm right of the middle of the lower edge of a busy view. The nearest place for its balloon, straight under
        // it, is on the caption "Iso 1:2" (about 10 mm either side of the middle); a little further out to the right there is room.
        let probe = try sheet(bill(1), anchors: [1: [[0, 0]]], busy: true)
        let iso = try #require(probe.placements.first { $0.side == .iso })
        let factor = (iso.high.x - iso.low.x) / 105
        let drawn = try sheet(bill(1), anchors: [1: [[52.5 + 12 / factor, -3]]], busy: true)
        let caption = try #require(drawn.items.compactMap { item -> CADSheet.Box? in
            if case .text(let text, let at, let height, let anchor) = item, text.hasPrefix("Iso ") { CADSheet.Box(of: text, at: at, height: height, anchor: anchor) } else { nil }
        }.first)
        let found = try #require(balloons(drawn).first)
        let box = CADSheet.Box(low: found.centre - Self.radius, high: found.centre + Self.radius)
        #expect(!box.overlaps(caption), "the balloon stands on the caption: \(box) against \(caption)")
    }

    @Test func aBalloonLeadsToTheBestOfThePointsOfItsPart() throws {
        // The first point is deep in the ruled view, the second on its edge: the leader starts at the second.
        let drawn = try sheet(bill(1), anchors: [1: [[52.5, 40], [0, 20]]], busy: true)
        let found = try #require(balloons(drawn).first)
        let leader = try #require(leaders(to: found.centre, in: drawn).first)
        let edge = try paper([0, 20], in: drawn)
        #expect(simd_distance(leader[0], edge) < 1e-6, "the leader starts at \(leader[0]), not at the edge of the view \(edge)")
    }

    @Test func aBalloonKeepsToTheRoomOfTheViewAlthoughTheRoomIsRuledAndBeyondIsClear() {
        // A view 60 x 40 mm at 1:1 with parts at its four corners; the room it keeps, 10 mm round it and the caption row under it, and 1 mm
        // beyond are ruled in squares of 3 mm. Paper beyond is clear, but a balloon is to stand in the room and pay for the ruling.
        let view = CADDrawing.View(
            side: .iso, visible: [.line([[0, 0], [60, 40]])], smooth: [], hidden: [],
            anchors: [[60, 0], [0, 40], [60, 40], [0, 0]].enumerated().map { CADDrawing.Anchor(item: $0.offset + 1, points: [$0.element]) })
        let placed = CADSheet.Placed(view: view, bounds: view.bounds, scale: .init(drawing: 1, part: 1), origin: [100, 100], margin: 10)
        let room = CADSheet.Box(low: [90, 84], high: [170, 150])
        let ruled = room.inflated(by: 1)
        let ruling = stride(from: ruled.low.y, through: ruled.high.y, by: 3).map { CADSheet.Item.polyline([[ruled.low.x, $0], [ruled.high.x, $0]], .visible) }
            + stride(from: ruled.low.x, through: ruled.high.x, by: 3).map { CADSheet.Item.polyline([[$0, ruled.low.y], [$0, ruled.high.y]], .visible) }
        let found = balloons(in: CADSheet.balloons(of: placed, upTo: 4, among: CADSheet.Clearance(ruling)).items)
        #expect(found.count == 4, "\(found)")
        for balloon in found {
            let box = CADSheet.Box(low: balloon.centre - Self.radius, high: balloon.centre + Self.radius)
            #expect(box.low.x >= room.low.x && box.low.y >= room.low.y && box.high.x <= room.high.x && box.high.y <= room.high.y, "balloon \(balloon.number) is off the room: \(box) against \(room)")
        }
    }

    @Test func aViewOfTheGridWithAnchorsHasItsBalloonsOutsideItsBoxAndLeadersIntoIt() throws {
        // The section, the front view, numbers the part the isometric view hides: the point is in the middle of the view.
        var drawing = SheetFixtures.block(100, 50, 40)
        let front = try #require(drawing.views.firstIndex { $0.side == .front })
        let iso = try #require(drawing.views.firstIndex { $0.side == .iso })
        drawing.views[front].cut = .init(at: 25, loops: [[[0, 0], [100, 0], [100, 40], [0, 40]]])
        drawing.views[front].anchors = [CADDrawing.Anchor(item: 2, points: [[50, 20]])]
        drawing.views[iso].anchors = [CADDrawing.Anchor(item: 1, points: [[0, 20]])]
        drawing.bill = bill(2)
        let drawn = try SheetFixtures.sheet(drawing, title: "gearbox")
        let view = try #require(drawn.placements.first { $0.side == .front })
        let found = balloons(drawn)
        #expect(found.map(\.number).sorted() == ["1", "2"], "\(found)")
        let second = try #require(found.first { $0.number == "2" })
        let box = CADSheet.Box(low: second.centre - Self.radius, high: second.centre + Self.radius)
        #expect(!box.overlaps(CADSheet.Box(low: view.low, high: view.high)), "the balloon stands on the view: \(box) against \(view)")
        let leader = try #require(leaders(to: second.centre, in: drawn).first, "no leader reaches the balloon")
        #expect(simd_distance(leader[0], (view.low + view.high) / 2) < 1e-6, "the leader starts at the point of the part, \(leader[0])")
    }

    @Test func aBalloonOfAViewOfTheGridReachesAPointDeepInTheView() {
        // A point 60 mm from every side of a view 120 mm across: further than a leader of the isometric view goes.
        let view = CADDrawing.View(
            side: .front, visible: SheetFixtures.rectangle([0, 0], [120, 120]), smooth: [], hidden: [], anchors: [CADDrawing.Anchor(item: 1, points: [[60, 60]])])
        let placed = CADSheet.Placed(view: view, bounds: view.bounds, scale: .init(drawing: 1, part: 1), origin: [100, 40])
        let found = balloons(in: CADSheet.balloons(of: placed, upTo: 1, among: CADSheet.Clearance()).items)
        #expect(found.count == 1, "\(found)")
        for balloon in found {
            let box = CADSheet.Box(low: balloon.centre - Self.radius, high: balloon.centre + Self.radius)
            #expect(!box.overlaps(CADSheet.Box(low: [100, 40], high: [220, 160])), "the balloon stands on the view: \(box)")
            #expect(box.low.x >= 90 && box.low.y >= 30 && box.high.x <= 230 && box.high.y <= 170, "off the margin of the view: \(box)")
        }
    }

    @Test func aLineNothingShowsHasNoBalloon() throws {
        let drawn = try sheet(bill(3), anchors: [1: [[0, 20]], 3: [[105, 30]]])
        #expect(balloons(drawn).map(\.number).sorted() == ["1", "3"], "\(balloons(drawn))")
    }

    @Test func aLineThatTheListCutsOffHasNoBalloon() throws {
        // Fifteen lines: the list holds eleven and a row that counts the rest.
        let drawn = try sheet(bill(15), anchors: [3: [[0, 20]], 12: [[105, 30]]])
        #expect(balloons(drawn).map(\.number) == ["3"], "\(balloons(drawn))")
    }

    @Test func aDrawingWithoutPointsHasNoBalloons() throws {
        #expect(balloons(try sheet(bill(2), anchors: [:])).isEmpty)
    }

    @Test func aLineNothingShowsIsNamedUnnumbered() throws {
        #expect(try sheet(bill(3), anchors: [1: [[0, 20]], 3: [[105, 30]]]).unnumbered == [2])
        #expect(try sheet(bill(2), anchors: [:]).unnumbered == [1, 2])
    }

    @Test func everyLineThatShowsLeavesNoneUnnumbered() throws {
        #expect(try sheet(bill(2), anchors: both).unnumbered.isEmpty)
    }

    @Test func aLineThatTheListCutsOffIsUnnumberedToo() throws {
        // Fifteen lines, the list holds eleven: 12 shows in the view but has no row, so no balloon.
        let drawn = try sheet(bill(15), anchors: [3: [[0, 20]], 12: [[105, 30]]])
        #expect(drawn.unnumbered == [1, 2] + Array(4...15), "\(drawn.unnumbered)")
    }

    @Test func aDrawingWithoutAListHasNoUnnumberedLines() throws {
        #expect(try SheetFixtures.sheet(SheetFixtures.block(100, 50, 40), title: "block").unnumbered.isEmpty)
    }

    @Test func balloonsStandClearOfEachOtherAndOfTheLinesOfTheView() throws {
        // Three parts that show at one place: the balloons cannot all take the nearest spot.
        let drawn = try sheet(bill(3), anchors: [1: [[0, 20]], 2: [[0, 22]], 3: [[0, 24]]])
        let found = balloons(drawn)
        #expect(found.count == 3)
        for (index, balloon) in found.enumerated() {
            for other in found[(index + 1)...] {
                #expect(simd_distance(balloon.centre, other.centre) >= 2 * Self.radius, "balloons \(balloon.number) and \(other.number) overlap")
            }
        }
        let iso = try #require(drawn.placements.first { $0.side == .iso })
        for balloon in found {
            // The view is a rectangle drawn as a line: a balloon may stand in it or beside it, but not on its sides.
            let c = balloon.centre
            let inside = c.x >= iso.low.x && c.x <= iso.high.x && c.y >= iso.low.y && c.y <= iso.high.y
            let gap = inside
                ? min(c.x - iso.low.x, iso.high.x - c.x, c.y - iso.low.y, iso.high.y - c.y)
                : simd_length(SIMD2(max(iso.low.x - c.x, 0, c.x - iso.high.x), max(iso.low.y - c.y, 0, c.y - iso.high.y)))
            #expect(gap >= Self.radius, "balloon \(balloon.number) stands on the lines of the view: \(c) against \(iso)")
        }
    }

    @Test func balloonsKeepOffTheOtherViewsTheTableAndTheFrame() throws {
        let drawn = try sheet(bill(4), anchors: [1: [[0, 20]], 2: [[105, 30]], 3: [[50, 100]], 4: [[50, -3]]])
        let table = CADSheet.Box(low: [167, 34], high: [287, 34 + 5 * 6])
        for balloon in balloons(drawn) {
            let box = CADSheet.Box(low: balloon.centre - Self.radius, high: balloon.centre + Self.radius)
            #expect(!box.overlaps(table), "balloon \(balloon.number) stands on the table")
            #expect(box.low.x >= 12 && box.low.y >= 12 && box.high.x <= 285 && box.high.y <= 198, "balloon \(balloon.number) is off the frame: \(box)")
            for placed in drawn.placements where placed.side != .iso {
                #expect(!box.overlaps(CADSheet.Box(low: placed.low, high: placed.high)), "balloon \(balloon.number) stands on the \(placed.side) view")
            }
        }
    }

    @Test func theIsometricViewLeavesRoomForTheBalloonsAndIsNoLargerThanWithout() throws {
        let with = try sheet(bill(2), anchors: both)
        let without = try sheet(bill(2), anchors: [:])
        let isoWith = try #require(with.placements.first { $0.side == .iso }), isoWithout = try #require(without.placements.first { $0.side == .iso })
        #expect(isoWith.high.x - isoWith.low.x <= isoWithout.high.x - isoWithout.low.x + 1e-9, "\(isoWith) against \(isoWithout)")
        #expect(with.scale == without.scale, "the balloons do not cost the views of the grid a step: \(with.scale.label) against \(without.scale.label)")
    }
}
