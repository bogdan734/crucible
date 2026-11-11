import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// The radius of a rounded corner: written once for each size with the count, by a leader that runs out from the middle of the
/// corner's arc. Drawings are made by hand, as in `CADSheetTests`: a plate 100 × 50 × 6 mm.
@Suite struct CADSheetRadiusTests {
    private func plate(arcs: [CADDrawing.Arc], holes: [(x: Double, y: Double, r: Double)] = []) throws -> CADSheet {
        var drawing = SheetFixtures.block(100, 50, 6, holes: holes)
        let top = try #require(drawing.views.firstIndex { $0.side == .top })
        drawing.views[top].arcs = arcs
        return try CADSheet(drawing, title: "plate", date: SheetFixtures.day)
    }

    /// The four corners of the top view rounded with `radius`.
    private func corners(_ radius: Double) -> [CADDrawing.Arc] {
        [
            .init(centre: [radius, radius], radius: radius, middle: -135), .init(centre: [100 - radius, radius], radius: radius, middle: -45),
            .init(centre: [100 - radius, 50 - radius], radius: radius, middle: 45), .init(centre: [radius, 50 - radius], radius: radius, middle: 135),
        ]
    }

    @Test func theRoundedCornersOfAPlateAreWrittenAsOneRadiusWithTheirCountAndALeaderFromTheOneUpAndRight() throws {
        let rounded = try plate(arcs: corners(5))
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
        let arcs = Array(corners(5).suffix(2)) + [CADDrawing.Arc(centre: [20, 20], radius: 2, middle: 90)]
        let mixed = try plate(arcs: arcs)
        #expect(mixed.dimensions == ["100", "6", "50", "2× R5", "R2"], "\(mixed.dimensions)")
    }

    @Test func theRadiiAreWrittenAfterTheHolesAndTheirPlaces() throws {
        let both = try plate(arcs: corners(5), holes: [(20, 10, 3)])
        #expect(both.dimensions == ["100", "6", "50", "Ø6", "0", "20", "0", "10", "4× R5"], "\(both.dimensions)")
    }

    @Test func aViewWithNoArcsHasNoRadius() throws {
        #expect(try plate(arcs: []).dimensions == ["100", "6", "50"])
    }
}
