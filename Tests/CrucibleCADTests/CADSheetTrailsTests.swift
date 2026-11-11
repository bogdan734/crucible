import Testing
import simd

@testable import CrucibleCAD

/// The trails of an exploded isometric view: each is drawn as a centre line from where its part stands assembled to where it was
/// moved to.
@Suite struct CADSheetTrailsTests {
    private func square(_ side: CADDrawing.Side, trails: [[SIMD2<Double>]] = []) -> CADDrawing.View {
        CADDrawing.View(
            side: side, visible: [.line([[0, 0], [40, 0], [40, 30], [0, 30], [0, 0]])], smooth: [], hidden: [], trails: trails)
    }

    private func centreLines(_ sheet: CADSheet) -> [[SIMD2<Double>]] {
        sheet.items.compactMap { item in
            if case .polyline(let points, .centre) = item { points } else { nil }
        }
    }

    @Test func aTrailIsACentreLineBetweenItsEndsAtTheScaleOfItsView() throws {
        let trail: [SIMD2<Double>] = [[10, 5], [10, 25]]
        let sheet = try CADSheet(CADDrawing(views: [square(.front), square(.iso, trails: [trail])]), title: "t")
        let iso = try #require(sheet.placements.first { $0.side == .iso })
        let factor = (iso.high.x - iso.low.x) / 40
        let found = centreLines(sheet)
        #expect(found.count == 1, "\(found)")
        let line = try #require(found.first)
        #expect(line.count == 2 && simd_distance(line[0], iso.low + trail[0] * factor) < 1e-9 && simd_distance(line[1], iso.low + trail[1] * factor) < 1e-9, "\(line) in \(iso)")
    }

    @Test func aViewWithNoTrailsDrawsNoCentreLines() throws {
        let sheet = try CADSheet(CADDrawing(views: [square(.front), square(.iso)]), title: "t")
        #expect(centreLines(sheet).isEmpty)
    }
}
