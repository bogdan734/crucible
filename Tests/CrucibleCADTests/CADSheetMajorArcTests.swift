import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// A circle that a view draws in pieces covering more than half a turn (a shaft seen end on, with a keyway or a flat) is sized by its
/// diameter, not by a radius: "Ø20", where the pieces would have said "2× R10". Drawings are made by hand, as in `CADSheetTests`: a
/// plate 100 × 50 × 6 mm whose top view has the arcs.
@Suite struct CADSheetMajorArcTests {
    private func arc(_ centre: SIMD2<Double>, _ radius: Double, middle: Double, span: Double) -> CADDrawing.Arc {
        .init(centre: centre, radius: radius, middle: middle, span: span)
    }

    private func plate(arcs: [CADDrawing.Arc]) throws -> CADSheet {
        var drawing = SheetFixtures.block(100, 50, 6)
        let top = try #require(drawing.views.firstIndex { $0.side == .top })
        drawing.views[top].arcs = arcs
        return try CADSheet(drawing, title: "plate", date: SheetFixtures.day)
    }

    /// What the sheet writes of the circles: the diameters and the radii, in order. (An arc's ends and top stand at places that are
    /// written as ordinates too, which is no concern here.)
    private func notes(_ sheet: CADSheet) -> [String] { sheet.dimensions.filter { $0.contains("Ø") || $0.contains("R") } }

    private func leaders(_ sheet: CADSheet) -> [[SIMD2<Double>]] {
        sheet.items.compactMap { item in
            if case .polyline(let points, .dimension) = item, points.count == 3 { points } else { nil }
        }
    }

    @Test func aCircleDrawnInTwoPiecesThatCoverMoreThanAHalfTurnIsWrittenByItsDiameter() throws {
        // A keyway at the top and a flat at the bottom: pieces of 140° leave 40° open at each.
        let keyed = try plate(arcs: [arc([50, 25], 10, middle: 180, span: 140), arc([50, 25], 10, middle: 0, span: 140)])
        #expect(notes(keyed) == ["Ø20"], "\(keyed.dimensions)")
    }

    @Test func aSingleArcOfMoreThanAHalfTurnIsAlsoADiameter() throws {
        let clip = try plate(arcs: [arc([50, 25], 10, middle: 270, span: 200)])
        #expect(notes(clip) == ["Ø20"], "\(clip.dimensions)")
    }

    @Test func aHalfTurnOrLessStaysARadius() throws {
        let half = try plate(arcs: [arc([50, 25], 10, middle: 90, span: 180)])
        #expect(notes(half) == ["R10"], "\(half.dimensions)")
        let halves = try plate(arcs: [arc([50, 25], 10, middle: 90, span: 90), arc([50, 25], 10, middle: -90, span: 90)])
        #expect(notes(halves) == ["2× R10"], "\(halves.dimensions)")
    }

    @Test func piecesThatLieOnOneAnotherCountOnce() throws {
        // From 300° through 0° to 60°, and from 20° to 100°: together 300° to 100°, 160°. Counted piece by piece they would be 200°.
        let overlapped = try plate(arcs: [arc([50, 25], 10, middle: 0, span: 120), arc([50, 25], 10, middle: 60, span: 80)])
        #expect(notes(overlapped) == ["2× R10"], "\(overlapped.dimensions)")
        // The same first piece with one from 75° to 225°: 120° and 150° that do not meet, 270°.
        let apart = try plate(arcs: [arc([50, 25], 10, middle: 0, span: 120), arc([50, 25], 10, middle: 150, span: 150)])
        #expect(notes(apart) == ["Ø20"], "\(apart.dimensions)")
    }

    @Test func arcsOfTwoCirclesOfOneSizeAreNotOneCircle() throws {
        // 120° of each circle, 240° of the one size: but they are two circles, and neither is more than half drawn.
        let two = try plate(arcs: [arc([25, 25], 10, middle: 90, span: 120), arc([75, 25], 10, middle: 90, span: 120)])
        #expect(notes(two) == ["2× R10"], "\(two.dimensions)")
    }

    @Test func circlesOfOneSizeAreOneNoteWithTheirCount() throws {
        let keyed: (SIMD2<Double>) -> [CADDrawing.Arc] = { [self.arc($0, 10, middle: 180, span: 140), self.arc($0, 10, middle: 0, span: 140)] }
        let pair = try plate(arcs: keyed([25, 25]) + keyed([75, 25]))
        #expect(notes(pair) == ["2× Ø20"], "\(pair.dimensions)")
    }

    @Test func diametersAndRadiiAreWrittenLargestFirstAndADiameterBeforeARadiusOfTheSameSize() throws {
        let mixed = try plate(arcs: [
            arc([10, 10], 10, middle: -135, span: 90), arc([50, 25], 10, middle: 270, span: 200), arc([80, 25], 15, middle: 270, span: 200),
            arc([4, 46], 4, middle: 135, span: 90),
        ])
        #expect(notes(mixed) == ["Ø30", "Ø20", "R10", "R4"], "\(mixed.dimensions)")
    }

    @Test func theLeaderOfADiameterLeavesTheLongestPieceAndNotTheGap() throws {
        // A piece from -100° to 100° and one of 40° at the left; the circle is open from 100° to 160° and from 200° to 260°.
        let sheet = try plate(arcs: [arc([50, 25], 10, middle: 180, span: 40), arc([50, 25], 10, middle: 0, span: 200)])
        let top = try #require(sheet.placements.first { $0.side == .top })
        let centre = top.low + SIMD2<Double>(50, 25) * sheet.scale.factor
        let radius = 10 * sheet.scale.factor
        let starts = leaders(sheet).map(\.[0]).filter { abs(simd_distance($0, centre) - radius) < 1e-6 }
        let start = try #require(starts.first, "no leader leaves the circle: \(leaders(sheet))")
        let way = start - centre
        #expect(abs(atan2(way.y, way.x) * 180 / .pi) <= 95, "the leader leaves at \(atan2(way.y, way.x) * 180 / .pi)°, away from the long piece")
    }
}
