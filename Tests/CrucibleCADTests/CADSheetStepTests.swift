import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// Where the edges of a view stand inside it, off its sides: the thickness of a bracket, the walls of a pocket. Written as ordinates from
/// the corner of the view, like the holes. Drawings are made by hand, as in `CADSheetTests`.
@Suite struct CADSheetStepTests {
    /// The front of an L bracket, a flange w long and a post h tall, both t thick: six edges, a stroke of two points each.
    private func bracket(_ w: Double = 80, _ h: Double = 50, _ t: Double = 5) -> CADDrawing.View {
        let corners: [SIMD2<Double>] = [[0, 0], [w, 0], [w, t], [t, t], [t, h], [0, h]]
        var edges: [CADDrawing.Stroke] = []
        for index in corners.indices { edges.append(.line([corners[index], corners[(index + 1) % corners.count]])) }
        return .init(side: .front, visible: edges, smooth: [], hidden: [])
    }

    private func sheet(_ view: CADDrawing.View) throws -> CADSheet {
        try CADSheet(CADDrawing(views: [view]), title: "part", date: SheetFixtures.day)
    }

    private func words(_ sheet: CADSheet) -> [(text: String, at: SIMD2<Double>)] {
        sheet.items.compactMap { if case .text(let text, let at, _, _) = $0 { (text, at) } else { nil } }
    }

    @Test func theThicknessOfABracketIsWrittenWhereItsEdgesStand() throws {
        let plate = try sheet(bracket())
        #expect(plate.dimensions == ["80", "50", "0", "5", "0", "5"], "\(plate.dimensions)")
        let front = try #require(plate.placements.first { $0.side == .front })
        let factor = plate.scale.factor
        // The inner face of the post stands 5 across: its number is over the view, above the end of the face.
        let across = front.low.x + 5 * factor
        #expect(words(plate).contains { $0.text == "5" && abs($0.at.x - across) < 1e-9 && $0.at.y > front.high.y }, "\(words(plate))")
        // The top of the flange stands 5 up: its number is right of the view, level with the edge.
        let level = front.low.y + 5 * factor
        #expect(words(plate).contains { $0.text == "5" && $0.at.x > front.high.x && abs($0.at.y + 3.5 / 2 - level) < 1e-9 }, "\(words(plate))")
    }

    @Test func aViewWithTheStepsOfAnEarlierViewDoesNotWriteThemAgain() throws {
        // The front and the side of a bracket with the same outline: the places are written once, over and right of the front.
        func side(_ view: CADDrawing.View, _ side: CADDrawing.Side) -> CADDrawing.View { .init(side: side, visible: view.visible, smooth: [], hidden: []) }
        let twin = try CADSheet(
            CADDrawing(views: [bracket(), side(bracket(), .left)]), title: "part", date: SheetFixtures.day)
        #expect(twin.dimensions == ["80", "50", "80", "0", "5", "0", "5"], "\(twin.dimensions)")
        // A side with other steps writes its own.
        let other = try CADSheet(
            CADDrawing(views: [bracket(), side(bracket(80, 50, 8), .left)]), title: "part", date: SheetFixtures.day)
        #expect(other.dimensions == ["80", "50", "80", "0", "5", "0", "5", "0", "8", "0", "8"], "\(other.dimensions)")
    }

    @Test func theSidesOfTheViewAreNoSteps() throws {
        let plain = try sheet(.init(side: .front, visible: SheetFixtures.rectangle([0, 0], [80, 50]), smooth: [], hidden: []))
        #expect(plain.dimensions == ["80", "50"], "\(plain.dimensions)")
    }

    @Test func aSlantedEdgeAndAnEdgeOfSeveralPointsAreNoSteps() throws {
        // A rectangle with a corner taken off, and a curve inside it: the edges along the sides are the sides, the rest is not square. The
        // corner is a cut of 5 at 45°, written as one, and the curve is nothing a drawing writes.
        let view = CADDrawing.View(
            side: .front,
            visible: [
                .line([[0, 0], [80, 0]]), .line([[80, 0], [80, 50]]), .line([[80, 50], [5, 50]]), .line([[5, 50], [0, 45]]), .line([[0, 45], [0, 0]]),
                .line([[20, 10], [25, 13], [30, 10]]),
            ], smooth: [], hidden: [])
        #expect(try sheet(view).dimensions == ["80", "50", "5×45°"])
    }

    @Test func aHoleAndAnEdgeAtOneDistanceShareOneNumber() throws {
        // A pocket 20…60 across and 10…40 up in a plate 100 × 50, and a hole 20 across, on the middle line up.
        let top = CADDrawing.View(
            side: .top, visible: SheetFixtures.rectangle([0, 0], [100, 50]) + SheetFixtures.rectangle([20, 10], [60, 40]) + [.circle(centre: [20, 25], radius: 3)],
            smooth: [], hidden: [])
        let plate = try sheet(top)
        #expect(plate.dimensions == ["100", "50", "Ø6", "0", "20", "60", "0", "10", "40"], "\(plate.dimensions)")
    }

    @Test func anEdgeOnTheMiddleLineIsWrittenAllTheSame() throws {
        // Unlike a hole, which the centre lines of the part already place, a rib in the middle has nothing else to say where it is.
        let ribbed = CADDrawing.View(
            side: .front, visible: SheetFixtures.rectangle([0, 0], [100, 20]) + [.line([[50, 0], [50, 20]])], smooth: [], hidden: [])
        #expect(try sheet(ribbed).dimensions == ["100", "20", "0", "50"])
    }

    @Test func moreStepsThanTheNumbersFitAreNotWritten() throws {
        func ribs(_ count: Int) -> CADDrawing.View {
            var edges = SheetFixtures.rectangle([0, 0], [100, 20])
            for index in 1...count { edges.append(.line([[Double(index) * 10, 0], [Double(index) * 10, 20]])) }
            return .init(side: .front, visible: edges, smooth: [], hidden: [])
        }
        let eight = try sheet(ribs(8))
        #expect(eight.dimensions == ["100", "20", "0", "10", "20", "30", "40", "50", "60", "70", "80"], "\(eight.dimensions)")
        #expect(try sheet(ribs(9)).dimensions == ["100", "20"], "nine ribs crowd the numbers, so none is written")
    }

    @Test func aSlotIsLocatedByTheTipsOfItsRoundedEndsAndByItsStraightEdges() throws {
        // A slot 8 wide in a plate 80 × 40, its straight edges at 16 and 24 from x 28 to 52 and its ends half circles of 4 about (28, 20)
        // and (52, 20): the tips stand at 24 and 56, where no edge of the view does.
        let slot = CADDrawing.View(
            side: .top, visible: SheetFixtures.rectangle([0, 0], [80, 40]) + [.line([[28, 16], [52, 16]]), .line([[28, 24], [52, 24]])],
            smooth: [], hidden: [],
            arcs: [.init(centre: [28, 20], radius: 4, middle: 180, span: 180), .init(centre: [52, 20], radius: 4, middle: 0, span: 180)])
        let plate = try sheet(slot)
        #expect(plate.dimensions == ["80", "40", "0", "24", "56", "0", "16", "24", "2× R4"], "\(plate.dimensions)")
    }

    @Test func theRoundedEndOfABarAtTheSideOfTheViewIsNoPlaceOfItsOwn() throws {
        // A bar 80 × 12 with its right end half round: the arc stands furthest right at the side of the view, and furthest up and down at the
        // two sides of it, where the straight edges meet it.
        let bar = CADDrawing.View(
            side: .top, visible: [.line([[0, 0], [74, 0]]), .line([[74, 12], [0, 12]]), .line([[0, 12], [0, 0]])], smooth: [], hidden: [],
            arcs: [.init(centre: [74, 6], radius: 6, middle: 0, span: 180)])
        #expect(try sheet(bar).dimensions == ["80", "12", "R6"])
    }

    @Test func aRingCutInPiecesIsNotTheEndOfAnything() throws {
        // A circle of 8 in three arcs, a quarter, a half and a quarter, as the end of a bent pipe is seen: the half turns far enough to round
        // off a slot, but the other two close the circle with it. No place is written for the ends of the arcs, and the circle is sized by
        // its diameter.
        let ring = CADDrawing.View(
            side: .top, visible: SheetFixtures.rectangle([0, 0], [80, 40]), smooth: [], hidden: [],
            arcs: [
                .init(centre: [40, 20], radius: 8, middle: 45, span: 90), .init(centre: [40, 20], radius: 8, middle: 180, span: 180),
                .init(centre: [40, 20], radius: 8, middle: -45, span: 90),
            ])
        let written = try sheet(ring).dimensions
        #expect(written == ["80", "40", "Ø16"], "\(written)")
    }

    @Test func aRoundedCornerOrAFilletTurnsTooLittleToHaveItsTipsWritten() throws {
        // A quarter and a third of a circle of 6, away from the sides of the view: the radius is written, the tips of the arcs are not.
        let rounded = CADDrawing.View(
            side: .top, visible: SheetFixtures.rectangle([0, 0], [80, 40]), smooth: [], hidden: [],
            arcs: [.init(centre: [20, 20], radius: 6, middle: 45, span: 90), .init(centre: [60, 20], radius: 6, middle: 90, span: 120)])
        #expect(try sheet(rounded).dimensions == ["80", "40", "2× R6"])
    }

    @Test func edgesBehindThePartAndASectionAreLeftAlone() throws {
        let hidden = CADDrawing.View(
            side: .front, visible: SheetFixtures.rectangle([0, 0], [80, 50]), smooth: [], hidden: [.line([[5, 0], [5, 50]]), .line([[0, 5], [80, 5]])])
        #expect(try sheet(hidden).dimensions == ["80", "50"])
        // A section of a block with a hole: the walls of the hole are edges of the cut, and the hole is written where it is a circle.
        var drawing = SheetFixtures.block(100, 50, 30)
        let front = try #require(drawing.views.firstIndex { $0.side == .front })
        let top = try #require(drawing.views.firstIndex { $0.side == .top })
        let slabs: [[SIMD2<Double>]] = [[[0, 0], [40, 0], [40, 30], [0, 30]], [[60, 0], [100, 0], [100, 30], [60, 30]]]
        drawing.views[front].visible = SheetFixtures.rectangle([0, 0], [40, 30]) + SheetFixtures.rectangle([60, 0], [100, 30])
        drawing.views[front].cut = .init(at: 25, loops: slabs)
        drawing.views[top].cutLine = .init(from: [0, 25], to: [100, 25], look: [0, 1])
        #expect(try CADSheet(drawing, title: "part", date: SheetFixtures.day).dimensions == ["100", "30", "50"])
    }

    /// 250 mm across takes 272 of the 277 mm at 1:1, with no room for the numbers of heights, which stand right of the view.
    @Test func theRoomForHeightsIsKeptForAStepHeightAndNotForAStepAcross() throws {
        func front(_ step: CADDrawing.Stroke) throws -> CADSheet {
            try sheet(.init(side: .front, visible: SheetFixtures.rectangle([0, 0], [250, 40]) + [step], smooth: [], hidden: []))
        }
        #expect(try front(.line([[100, 0], [100, 40]])).scale.label == "1:1", "a step across has its number over the view")
        #expect(try front(.line([[100, 10], [250, 10]])).scale.label == "1:2", "a step up has its number right of the view")
    }
}
