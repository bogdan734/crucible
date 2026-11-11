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

    @Test func theIsometricViewOfAnExplodedAssemblyTakesTheLargestScaleThatFitsItsRoomAndAnotherNoMoreThanTheGrids() throws {
        // A part 250 x 150 seen from the front takes the grid down to a scale of 1:2; an isometric view 40 x 40 is held to that, unless the
        // parts are pulled apart, which is what the sheet is for, and then it is as large as its room allows.
        func drawing(trails: [[SIMD2<Double>]]) -> CADDrawing {
            CADDrawing(views: [
                CADDrawing.View(side: .front, visible: [.line([[0, 0], [250, 0], [250, 150], [0, 150], [0, 0]])], smooth: [], hidden: []),
                CADDrawing.View(side: .iso, visible: [.line([[0, 0], [40, 0], [40, 40], [0, 40], [0, 0]])], smooth: [], hidden: [], trails: trails),
            ])
        }
        func isoScale(_ sheet: CADSheet) throws -> Double {
            let iso = try #require(sheet.placements.first { $0.side == .iso })
            return (iso.high.x - iso.low.x) / 40
        }
        let held = try CADSheet(drawing(trails: []), title: "t")
        let free = try CADSheet(drawing(trails: [[[10, 10], [10, 30]]]), title: "t")
        let (heldScale, freeScale) = (try isoScale(held), try isoScale(free))
        #expect(heldScale <= held.scale.factor + 1e-9, "no larger than the front view: \(heldScale) against \(held.scale.factor)")
        #expect(freeScale > free.scale.factor, "an exploded view fills its room: \(freeScale) against \(free.scale.factor)")
        #expect(free.scale == held.scale, "the other views are drawn as before")
    }

    @Test func anAxisOfAViewIsACentreLineAtTheScaleOfItsView() throws {
        let axis: [SIMD2<Double>] = [[30, -2], [30, 42]]
        let view = CADDrawing.View(side: .front, visible: [.line([[0, 0], [60, 0], [60, 40], [0, 40], [0, 0]])], smooth: [], hidden: [], axes: [axis])
        let sheet = try CADSheet(CADDrawing(views: [view]), title: "t")
        let front = try #require(sheet.placements.first { $0.side == .front })
        let factor = (front.high.x - front.low.x) / 60
        let found = centreLines(sheet)
        #expect(found.count == 1, "\(found)")
        let line = try #require(found.first)
        #expect(simd_distance(line[0], front.low + axis[0] * factor) < 1e-9 && simd_distance(line[1], front.low + axis[1] * factor) < 1e-9, "\(line) in \(front)")
    }

    @Test func aViewWithNoTrailsDrawsNoCentreLines() throws {
        let sheet = try CADSheet(CADDrawing(views: [square(.front), square(.iso)]), title: "t")
        #expect(centreLines(sheet).isEmpty)
    }
}
