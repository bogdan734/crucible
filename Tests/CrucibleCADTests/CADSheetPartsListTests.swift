import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// The sheet of an assembly: the list of its parts above the title block, the room it takes from the views, and the mass of the whole in
/// the title block. Drawings are made by hand, as in `CADSheetTests`: a block 120 × 60 × 30 mm with a bill.
@Suite struct CADSheetPartsListTests {
    private typealias Line = CADDrawing.BillLine

    /// The foot of the list is the top of the title block, at y = 34; a row is 6 mm.
    private static let foot = 34.0
    private static let row = 6.0

    private let two = [Line(name: "Block", count: 1, material: "steel", mass: 0.0603), Line(name: "Pin", count: 2, material: "aluminium", mass: 0.00229)]

    private func sheet(_ bill: [Line], block: (Double, Double, Double) = (120, 60, 30)) throws -> CADSheet {
        var drawing = SheetFixtures.block(block.0, block.1, block.2)
        drawing.bill = bill
        return try SheetFixtures.sheet(drawing, title: "gearbox")
    }

    /// The texts standing in the row `index` above the foot of the list (0 is the head of the columns), left to right.
    private func texts(of sheet: CADSheet, inRow index: Int) -> [String] {
        let baseline = Self.foot + Double(index) * Self.row + 1.5
        let found = sheet.items.compactMap { item -> (String, Double)? in
            if case .text(let text, let at, _, _) = item, abs(at.y - baseline) < 1e-6, at.x > 167 { (text, at.x) } else { nil }
        }
        return found.sorted { $0.1 < $1.1 }.map(\.0)
    }

    private func texts(_ sheet: CADSheet) -> [String] {
        sheet.items.compactMap { if case .text(let text, _, _, _) = $0 { text } else { nil } }
    }

    private func table(rows: Int) -> CADSheet.Box { .init(low: [167, Self.foot], high: [287, Self.foot + Double(rows) * Self.row]) }

    @Test func theBillIsATableAboveTheTitleBlockWithItsHeadAtTheFoot() throws {
        let list = try sheet(two)
        #expect(texts(of: list, inRow: 0) == ["No.", "Name", "Qty", "Material", "Mass/pc"], "the mass is of one part, not of the line: \(texts(of: list, inRow: 0))")
        #expect(texts(of: list, inRow: 1) == ["1", "Block", "1", "steel", "60.3 g"], "\(texts(of: list, inRow: 1))")
        #expect(texts(of: list, inRow: 2) == ["2", "Pin", "2", "aluminium", "2.29 g"], "\(texts(of: list, inRow: 2))")
        #expect(texts(of: list, inRow: 3).isEmpty, "nothing stands above the last line")
        // The table is as wide as the title block and rises 18 mm: a head and two lines.
        let outline = list.items.contains {
            if case .polyline(let points, .title) = $0 { points.contains([167, 52]) && points.contains([287, 52]) && points.contains([287, 34]) } else { false }
        }
        #expect(outline, "no frame round the table")
    }

    @Test func aPartThatCannotBeWeighedHasADashForItsMaterialAndMass() throws {
        let list = try sheet([Line(name: "Bolt", count: 4)])
        #expect(texts(of: list, inRow: 1) == ["1", "Bolt", "4", "—", "—"], "\(texts(of: list, inRow: 1))")
    }

    @Test func aDrawingWithoutABillHasNoTable() throws {
        let alone = try sheet([])
        #expect(!alone.items.contains { if case .text("Qty", _, _, _) = $0 { true } else { false } })
        #expect(texts(of: alone, inRow: 0).isEmpty)
    }

    @Test func theViewsAndTheCornerOfTheIsometricViewStayAboveTheTable() throws {
        // Eight lines and a head: the table rises 54 mm, to y = 88.
        let lines = (1...8).map { Line(name: "Part \($0)", count: 1, material: "steel", mass: 0.01) }
        let crowded = try sheet(lines)
        let list = table(rows: 9)
        for placed in crowded.placements {
            // A view and the width written under it, 12 mm.
            let claim = CADSheet.Box(low: placed.low - SIMD2(0, 12), high: placed.high)
            if placed.side == .iso {
                #expect(placed.low.y >= list.high.y || placed.high.x <= list.low.x, "iso stands in the table: \(placed)")
            } else {
                #expect(!claim.overlaps(list), "\(placed.side) stands in the table: \(placed)")
            }
        }
        #expect(crowded.placements.count == 4, "no view was dropped")
        // The room the table takes may cost a step of the scale, never a gain.
        let free = try sheet([])
        #expect(crowded.scale.factor <= free.scale.factor, "\(crowded.scale.label) against \(free.scale.label)")
    }

    @Test func theIsometricViewStandsRightOfTheViewsWhenTheCornerUnderTheLeftViewIsTooLowForTheScaleOfTheGrid() throws {
        // A plate 60 x 40 x 40 at 1:1, whose isometric view is 70 x 83 mm at that scale, and a list of eight lines, to y = 88. The corner
        // under the left view is 38 mm high, too low for any isometric view; the strip right of the views is 119 x 102.
        let lines = (1...8).map { Line(name: "Part \($0)", count: 1, material: "steel", mass: 0.01) }
        let crowded = try sheet(lines, block: (60, 40, 40))
        #expect(crowded.scale.label == "1:1", "the list costs the grid no step: \(crowded.scale.label)")
        #expect(texts(crowded).contains("Iso 1:1"), "the isometric view is at the scale of the others: \(texts(crowded).filter { $0.hasPrefix("Iso") })")
        let iso = try #require(crowded.placements.first { $0.side == .iso })
        let left = try #require(crowded.placements.first { $0.side == .left })
        #expect(iso.low.x >= left.high.x, "right of the left view: \(iso) against \(left)")
        #expect(!CADSheet.Box(low: iso.low, high: iso.high).overlaps(table(rows: 9)), "iso stands in the table: \(iso)")
        #expect(iso.high.y <= 190 && iso.high.x <= 287, "\(iso)")
    }

    @Test func aLongListCostsTheGridNoStepWhenTheIsometricViewCanStandRightOfIt() throws {
        // The same plate and a list of fifteen lines (it holds eleven and a count of the rest, 78 mm, to y = 112): the corner under the
        // left view is 14 mm high; the strip right of the views is 119 x 78 mm, room for the isometric view at 1:2.
        let lines = (1...15).map { Line(name: "Part \($0)", count: 1, material: "steel", mass: 0.01) }
        let free = try sheet([], block: (60, 40, 40))
        let crowded = try sheet(lines, block: (60, 40, 40))
        #expect(crowded.scale == free.scale, "\(crowded.scale.label) against \(free.scale.label)")
        #expect(crowded.placements.count == 4, "no view was dropped")
        let iso = try #require(crowded.placements.first { $0.side == .iso })
        #expect(!CADSheet.Box(low: iso.low, high: iso.high).overlaps(table(rows: 13)), "iso stands in the table: \(iso)")
    }

    @Test func aListThatLeavesTheIsometricViewLessThanItsLeastRoomCostsTheGridAStep() throws {
        // A plate 120 x 60 x 60 at 1:1 and a list of fifteen lines (to y = 112): under the left view there is no room at all, and right
        // of the views 39 mm, less than the 45 the isometric view needs, so the views are set a step smaller.
        let lines = (1...15).map { Line(name: "Part \($0)", count: 1, material: "steel", mass: 0.01) }
        let free = try sheet([], block: (120, 60, 60))
        let crowded = try sheet(lines, block: (120, 60, 60))
        #expect(free.scale.label == "1:1", "the part alone: \(free.scale.label)")
        #expect(crowded.scale.factor < free.scale.factor, "with the list: \(crowded.scale.label)")
    }

    @Test func aViewThatWouldStandOnTheTableIsSetSmaller() throws {
        // The front and the left view of a part 60 × 100 × 125: at 1:1 the left view, 100 wide, stands from x = 116 to 216 and down to y = 65.
        // That is clear of the table, which rises to 58 for three lines, but not of the width written under the view, 12 mm.
        func drawing(_ bill: [Line]) -> CADDrawing {
            let front = CADDrawing.View(side: .front, visible: SheetFixtures.rectangle([0, 0], [60, 125]), smooth: [], hidden: [])
            let left = CADDrawing.View(side: .left, visible: SheetFixtures.rectangle([-100, 0], [0, 125]), smooth: [], hidden: [])
            return CADDrawing(views: [front, left], bill: bill)
        }
        let free = try SheetFixtures.sheet(drawing([]))
        let crowded = try SheetFixtures.sheet(drawing(two + [Line(name: "Bolt", count: 4)]))
        #expect(free.scale.label == "1:1", "the part alone: \(free.scale.label)")
        #expect(crowded.scale.factor < free.scale.factor, "with the list: \(crowded.scale.label)")
        let list = table(rows: 4)
        for placed in crowded.placements {
            #expect(!CADSheet.Box(low: placed.low - SIMD2(0, 12), high: placed.high).overlaps(list), "\(placed.side) stands in the table: \(placed)")
        }
    }

    @Test func aLongBillIsCutShortWithItsCountOfWhatIsLeftOut() throws {
        let lines = (1...15).map { Line(name: "Part \($0)", count: 1, material: "steel", mass: 0.01) }
        let long = try sheet(lines, block: (60, 30, 20))
        #expect(texts(of: long, inRow: 11) == ["11", "Part 11", "1", "steel", "10 g"], "\(texts(of: long, inRow: 11))")
        #expect(texts(of: long, inRow: 12) == ["… 4 more"], "\(texts(of: long, inRow: 12))")
        #expect(texts(of: long, inRow: 13).isEmpty)
    }

    @Test func aLongNameIsSetSmallerAndThenCutShort() throws {
        let list = try sheet([Line(name: "Hex bolt M8 × 40 zinc plated", count: 1, material: "steel", mass: 0.02)])
        let name = try #require(texts(of: list, inRow: 1).dropFirst().first)
        #expect(name.hasSuffix("…") && name.count <= 18, "\(name)")
        let heights = list.items.compactMap { item -> Double? in
            if case .text(let text, _, let height, _) = item, text == name { height } else { nil }
        }
        #expect(heights == [2.5], "the smallest letters, as the name is too long for the larger: \(heights)")
    }

    @Test func theTitleBlockOfAnAssemblyWritesWhatAllOfItWeighsWhenEveryLineCanBeWeighed() throws {
        // 60.3 g + 2 × 2.29 g = 64.88 g.
        let weighed = try sheet(two)
        let written = weighed.items.compactMap { item -> String? in
            if case .text(let text, let at, _, _) = item, at.y < 20, at.x > 167 { text } else { nil }
        }
        #expect(written.contains("Mass") && written.contains("64.9 g"), "\(written)")
        #expect(!written.contains("Material"), "an assembly has no one material: \(written)")
        let part = try sheet(two + [Line(name: "Bolt", count: 4)])
        let unweighed = part.items.compactMap { item -> String? in
            if case .text(let text, let at, _, _) = item, at.y < 20, at.x > 167 { text } else { nil }
        }
        #expect(!unweighed.contains("Mass"), "a mass that leaves a part out is not written: \(unweighed)")
    }

    @Test func aNoteKeepsOffAPlaceReserved() {
        // The radius of an arc turning right, as in `CADSheetClearanceTests`: its leader runs out to the right unless something is there.
        let arc = CADDrawing.Arc(centre: [0, 0], radius: 10, middle: 0, span: 180)
        let free = CADSheet.place(arc, centre: [100, 100], radius: 10, text: "R10", among: CADSheet.Clearance())
        let reserved = CADSheet.Box(low: [112, 90], high: [160, 110])
        #expect(free.text.overlaps(reserved) || free.line.contains(where: reserved.contains), "the first try runs into the place: \(free.line)")
        #expect(CADSheet.Clearance().cost(of: free) == 0 && CADSheet.Clearance(reserved: [reserved]).cost(of: free) >= 1000)
        let note = CADSheet.place(arc, centre: [100, 100], radius: 10, text: "R10", among: CADSheet.Clearance(reserved: [reserved]))
        #expect(!note.text.overlaps(reserved) && !note.line.contains(where: reserved.contains), "\(note.line)")
    }
}
