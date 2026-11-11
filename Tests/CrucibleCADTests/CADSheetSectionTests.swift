import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// A section on the sheet: the cut face hatched, the section named above its view, and the other views marked where it was cut.
/// The drawings are made by hand, as the engine would give them.
@Suite struct CADSheetSectionTests {
    /// A block 100 × 50 × 30 with a hole 20 mm across through it, cut across y halfway: the front view is the section, two slabs of
    /// cut face 40 mm wide with the hole between them; the top view sees the plane edge-on, and the viewer looks toward the back of
    /// the part, which is up on the sheet.
    private func sectioned() throws -> CADDrawing {
        var drawing = SheetFixtures.block(100, 50, 30)
        let front = try #require(drawing.views.firstIndex { $0.side == .front })
        let top = try #require(drawing.views.firstIndex { $0.side == .top })
        let slabs: [[SIMD2<Double>]] = [[[0, 0], [40, 0], [40, 30], [0, 30]], [[60, 0], [100, 0], [100, 30], [60, 30]]]
        drawing.views[front].visible = SheetFixtures.rectangle([0, 0], [40, 30]) + SheetFixtures.rectangle([60, 0], [100, 30])
        drawing.views[front].cut = .init(at: 25, loops: slabs)
        drawing.views[top].cutLine = .init(from: [0, 25], to: [100, 25], look: [0, 1])
        return drawing
    }

    private func placement(_ side: CADDrawing.Side, of sheet: CADSheet) throws -> CADSheet.Placement {
        try #require(sheet.placements.first { $0.side == side }, "no \(side) view")
    }

    private func polylines(_ sheet: CADSheet, _ style: CADSheet.Style) -> [[SIMD2<Double>]] {
        sheet.items.compactMap { if case .polyline(let points, style) = $0 { points } else { nil } }
    }

    @Test func theHatchIsAtFortyFiveDegreesEvenlySpacedAndOnlyOnTheMaterial() {
        let outer: [SIMD2<Double>] = [[0, 0], [40, 0], [40, 20], [0, 20]]
        let hole: [SIMD2<Double>] = [[15, 5], [25, 5], [25, 15], [15, 15]]
        let lines = CADSheet.hatching([outer, hole], spacing: 3)
        #expect(!lines.isEmpty)
        // Each runs up to the right: as far across as it climbs.
        for line in lines {
            let way = line.to - line.from
            #expect(way.x > 0 && abs(way.x - way.y) < 1e-9, "\(line)")
        }
        // Across, the lines are 3 mm apart: x - y is 3 √2 greater from each to the next.
        let offsets = Set(lines.map { (($0.from.x - $0.from.y) * 1000).rounded() }).sorted()
        for (first, second) in zip(offsets, offsets.dropFirst()) {
            #expect(abs(second - first - 3 * 2.0.squareRoot() * 1000) <= 1, "\(first) \(second)")
        }
        // None enters the hole, and together they are as long as the material is wide: 700 mm² at 3 mm apart.
        for line in lines {
            let middle = (line.from + line.to) / 2
            #expect(middle.x > 0 && middle.x < 40 && middle.y > 0 && middle.y < 20, "\(line)")
            #expect(!(middle.x > 15 && middle.x < 25 && middle.y > 5 && middle.y < 15), "\(line) is in the hole")
        }
        let length = lines.map { simd_distance($0.from, $0.to) }.reduce(0, +)
        #expect(abs(length - 700.0 / 3) < 0.03 * 700 / 3, "\(length)")
    }

    @Test func noLoopsHaveNoHatch() {
        #expect(CADSheet.hatching([], spacing: 3).isEmpty)
    }

    @Test func theCutFaceOfTheSectionViewIsHatchedAndNothingElseIs() throws {
        let sheet = try SheetFixtures.sheet(try sectioned())
        let front = try placement(.front, of: sheet)
        let hatch = polylines(sheet, .hatch)
        #expect(!hatch.isEmpty && hatch.allSatisfy { $0.count == 2 })
        // At 1:1 the slabs are 40 mm wide with 20 mm between them: no line is in the gap or outside the view.
        for line in hatch {
            let middle = (line[0] + line[1]) / 2 - front.low
            #expect(middle.y > 0 && middle.y < 30 && ((middle.x > 0 && middle.x < 40) || (middle.x > 60 && middle.x < 100)), "\(middle)")
        }
        #expect(polylines(try SheetFixtures.sheet(SheetFixtures.block(100, 50, 30)), .hatch).isEmpty, "a view that is no section has no hatch")
    }

    @Test func theSectionIsNamedAboveItsViewAndItsCuttingLineAtBothEndsOfTheOtherView() throws {
        let sheet = try SheetFixtures.sheet(try sectioned())
        let front = try placement(.front, of: sheet), top = try placement(.top, of: sheet)
        let name = sheet.items.compactMap { item -> (at: SIMD2<Double>, height: Double)? in
            if case .text("A–A", let at, let height, .centre) = item { (at, height) } else { nil }
        }
        #expect(name.count == 1 && abs(name[0].at.x - (front.low.x + front.high.x) / 2) < 1e-9 && name[0].at.y > front.high.y, "\(name)")

        // A mark is a stroke outside the view at the height of the cut, running outward, and a shaft at its outer end that points the
        // way the section is looked at, which is up the sheet; the arrowhead is a polyline of its own.
        let y = top.low.y + 25
        let cutting = polylines(sheet, .cutting)
        let marks = cutting.filter { $0.count == 3 && abs($0[0].y - y) < 1e-9 && abs($0[1].y - y) < 1e-9 }
        #expect(marks.count == 2 && cutting.count == 4, "two marks and the head of the arrow of each: \(cutting)")
        let left = marks.first { $0[0].x < top.low.x }, right = marks.first { $0[0].x > top.high.x }
        #expect(left != nil && right != nil, "one each side of the view: \(marks)")
        if let left, let right {
            #expect(left[1].x < left[0].x && right[1].x > right[0].x, "they run outward")
        }
        for mark in marks { #expect(abs(mark[2].x - mark[1].x) < 1e-9 && mark[2].y > y, "the shaft points up: \(mark)") }
        // The letter of each stands beyond the point of its arrow.
        let letters = sheet.items.compactMap { item -> SIMD2<Double>? in if case .text("A", let at, _, .centre) = item { at } else { nil } }
        #expect(letters.count == 2 && letters.allSatisfy { letter in marks.contains { $0[2].y < letter.y && abs($0[2].x - letter.x) < 1e-9 } }, "\(letters)")
    }

    @Test func theOverallSizesAreNotTakenFromASectionThatShowsOnlyAPartOfTheOutline() throws {
        // The cut half is narrower than the whole: 80 mm of the 100.
        var drawing = SheetFixtures.block(100, 50, 30)
        let front = try #require(drawing.views.firstIndex { $0.side == .front })
        drawing.views[front].visible = SheetFixtures.rectangle([0, 0], [80, 30])
        drawing.views[front].cut = .init(at: 25, loops: [[[0, 0], [80, 0], [80, 30], [0, 30]]])
        #expect(try SheetFixtures.sheet(drawing).dimensions == ["100", "30", "50"], "the width from the top view, not from the section")
    }

    @Test func theHatchIsThinAndTheCuttingLineThick() {
        #expect(CADSheet.Style.hatch.weight == CADSheet.Style.smooth.weight && CADSheet.Style.hatch.dashes.isEmpty)
        #expect(CADSheet.Style.cutting.weight > CADSheet.Style.visible.weight && CADSheet.Style.cutting.dashes.isEmpty)
    }

    @Test func theDxfKeepsTheHatchAndTheCuttingLineOnLayersOfTheirOwn() throws {
        let dxf = try SheetFixtures.sheet(try sectioned()).dxf()
        for layer in ["HATCH", "CUTTING"] {
            #expect(dxf.contains("\n2\n\(layer)\n"), "\(layer) is in the layer table")
            #expect(dxf.contains("\n8\n\(layer)\n"), "and something is drawn on it")
        }
        #expect(dxf.contains("\n70\n11\n"), "eleven layers: ten kinds of line and the text")
        #expect(dxf.contains("A\\U+2013A"), "the dash of the name, which is not ASCII")
    }

    @Test func theSvgDrawsTheHatchAndTheMarksLikeAnyOtherLine() throws {
        let sheet = try SheetFixtures.sheet(try sectioned())
        let svg = sheet.svg()
        let parser = XMLParser(data: Data(svg.utf8))
        #expect(parser.parse(), "\(String(describing: parser.parserError))")
        let drawn = svg.components(separatedBy: "<polyline ").count - 1
        #expect(drawn == sheet.items.filter { if case .polyline = $0 { true } else { false } }.count)
        #expect(svg.contains(">A–A</text>"))
    }

    @Test func theSheetOfASectionIsOnePdfPage() throws {
        let data = try SheetFixtures.sheet(try sectioned()).pdf()
        #expect(data.starts(with: Data("%PDF".utf8)))
    }
}
