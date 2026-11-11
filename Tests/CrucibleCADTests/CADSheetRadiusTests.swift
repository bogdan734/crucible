import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// The radius of a rounded corner: written once for each size with the count, by a leader that runs out from the middle of the
/// corner's arc. Drawings are made by hand, as in `CADSheetTests`: a plate 100 × 50 × 6 mm.
@Suite struct CADSheetRadiusTests {
    private func plate(arcs: [CADDrawing.Arc], holes: [(x: Double, y: Double, r: Double)] = [], outline: [CADDrawing.Stroke]? = nil) throws -> CADSheet {
        var drawing = SheetFixtures.block(100, 50, 6, holes: holes)
        let top = try #require(drawing.views.firstIndex { $0.side == .top })
        drawing.views[top].arcs = arcs
        if let outline { drawing.views[top].visible = outline + holes.map { .circle(centre: [$0.x, $0.y], radius: $0.r) } }
        return try CADSheet(drawing, title: "plate", date: SheetFixtures.day)
    }

    /// The top view of the plate with its four corners rounded as the engine would draw it: the straight edges between the arcs, and each
    /// arc a run of points.
    private func rounded(_ radius: Double) -> [CADDrawing.Stroke] {
        var strokes: [CADDrawing.Stroke] = [
            .line([[radius, 0], [100 - radius, 0]]), .line([[100, radius], [100, 50 - radius]]),
            .line([[100 - radius, 50], [radius, 50]]), .line([[0, 50 - radius], [0, radius]]),
        ]
        for arc in corners(radius) {
            strokes.append(.line((0...6).map { step in
                let angle = (arc.middle - 45 + 90 * Double(step) / 6) * .pi / 180
                return arc.centre + arc.radius * SIMD2(cos(angle), sin(angle))
            }))
        }
        return strokes
    }

    /// The four corners of the top view rounded with `radius`.
    private func corners(_ radius: Double) -> [CADDrawing.Arc] {
        [
            .init(centre: [radius, radius], radius: radius, middle: -135, span: 90), .init(centre: [100 - radius, radius], radius: radius, middle: -45, span: 90),
            .init(centre: [100 - radius, 50 - radius], radius: radius, middle: 45, span: 90), .init(centre: [radius, 50 - radius], radius: radius, middle: 135, span: 90),
        ]
    }

    @Test func theRoundedCornersOfAPlateAreWrittenAsOneRadiusWithTheirCountAndALeaderFromTheOneUpAndRight() throws {
        let rounded = try plate(arcs: corners(5), outline: self.rounded(5))
        #expect(rounded.dimensions == ["100", "6", "50", "4× R5"], "\(rounded.dimensions)")
        let top = try #require(rounded.placements.first { $0.side == .top })
        let factor = rounded.scale.factor
        // The leader leaves the middle of the arc of the corner at the upper right, in the direction of its middle.
        let middle = top.low + (SIMD2<Double>(95, 45) + 5 * SIMD2(cos(Double.pi / 4), sin(Double.pi / 4))) * factor
        let leaders = rounded.items.compactMap { item -> [SIMD2<Double>]? in
            if case .polyline(let points, .dimension) = item, points.count == 3 { points } else { nil }
        }
        #expect(leaders.contains { simd_distance($0[0], middle) < 1e-9 }, "\(leaders)")
        let words = rounded.items.compactMap { item -> String? in if case .text(let text, _, _, _) = item { text } else { nil } }
        #expect(words.contains("4× R5"))
    }

    @Test func radiiOfDifferentSizesAreWrittenLargestFirstAndALoneOneHasNoCount() throws {
        let arcs = Array(corners(5).suffix(2)) + [CADDrawing.Arc(centre: [20, 20], radius: 2, middle: 90, span: 90)]
        let mixed = try plate(arcs: arcs)
        #expect(mixed.dimensions == ["100", "6", "50", "2× R5", "R2"], "\(mixed.dimensions)")
    }

    @Test func theRadiiAreWrittenAfterTheHolesAndTheirPlaces() throws {
        let both = try plate(arcs: corners(5), holes: [(20, 10, 3)])
        #expect(both.dimensions == ["100", "6", "50", "Ø6", "0", "20", "0", "10", "4× R5"], "\(both.dimensions)")
    }

    @Test func theOverallSizeReachesTheFarthestPointOfAnArcThatItsLineStopsShortOf() throws {
        // A pin seen end on: two half circles of radius 10, each a run of points 25 degrees apart, so that none stands at the top or bottom.
        func half(_ start: Double) -> CADDrawing.Stroke {
            .line([0.0, 25, 50, 75, 100, 125, 150, 175, 180].map { SIMD2(10 * cos((start + $0) * .pi / 180), 10 * sin((start + $0) * .pi / 180)) })
        }
        let pin = CADDrawing.View(
            side: .top, visible: [half(0), half(180)], smooth: [], hidden: [],
            arcs: [.init(centre: [0, 0], radius: 10, middle: 90, span: 180), .init(centre: [0, 0], radius: 10, middle: -90, span: 180)])
        let sheet = try CADSheet(CADDrawing(views: [pin]), title: "pin", date: SheetFixtures.day)
        #expect(Array(sheet.dimensions.prefix(2)) == ["20", "20"], "\(sheet.dimensions)")
    }

    @Test func aSizeOfRoundingThatManyPiecesShareIsAPatternAndNotARadiusToWrite() throws {
        // The roots of the teeth of a gear are many pieces of one small radius, round a circle. Twenty-three are written, as any count
        // is; twenty-four are a pattern, which no radius says anything about.
        func pieces(_ count: Int) -> [CADDrawing.Arc] {
            (0..<count).map { number in
                let turn = 360 * Double(number) / Double(count)
                return CADDrawing.Arc(centre: [50 + 20 * cos(turn * .pi / 180), 25 + 20 * sin(turn * .pi / 180)], radius: 0.75, middle: turn > 180 ? turn - 360 : turn, span: 90)
            }
        }
        #expect(try plate(arcs: pieces(23)).dimensions.contains("23× R0.75"))
        let gear = try plate(arcs: pieces(24) + corners(5))
        #expect(!gear.dimensions.contains { $0.contains("R0.75") }, "\(gear.dimensions)")
        #expect(gear.dimensions.contains("4× R5"), "the corners of the plate are still written: \(gear.dimensions)")
    }

    @Test func aViewWithNoArcsHasNoRadius() throws {
        #expect(try plate(arcs: []).dimensions == ["100", "6", "50"])
    }
}
