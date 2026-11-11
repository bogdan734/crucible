import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// The numbers of the ordinates keep clear of the letter and the arrow of the marks that show where a section was cut, which stand at
/// the ends of the cutting line outside the view, where the numbers stand too. The thin stroke before them may be crossed by a line.
@Suite struct CADSheetMarkClearanceTests {
    /// The top view of a block 100 x 50 x 30 with holes seen end on, and a cutting line in it.
    private func sheet(holes: [(x: Double, y: Double, r: Double)], cut: CADDrawing.CutLine) throws -> CADSheet {
        var drawing = SheetFixtures.block(100, 50, 30, holes: holes)
        let top = try #require(drawing.views.firstIndex { $0.side == .top })
        drawing.views[top].cutLine = cut
        return try SheetFixtures.sheet(drawing)
    }

    private func texts(_ sheet: CADSheet) -> [(text: String, box: CADSheet.Box)] {
        sheet.items.compactMap { item in
            if case .text(let text, let at, let height, let anchor) = item { (text, CADSheet.Box(of: text, at: at, height: height, anchor: anchor)) } else { nil }
        }
    }

    /// The letter of the mark that stands farthest up (`axis` 1) or farthest right (`axis` 0 is across, so the farthest right).
    private func letter(_ sheet: CADSheet, far axis: Int) throws -> CADSheet.Box {
        let letters = texts(sheet).filter { $0.text == CADSheet.sectionLetter }.map(\.box)
        return try #require(letters.max { $0.high[axis] < $1.high[axis] }, "no letter of a cut")
    }

    @Test func aNumberOverAViewThatWouldStandOnTheLetterOfTheCutLeansAwayFromIt() throws {
        // The cut runs up the view at x = 18. Where its letter stands is found from the sheet of the cut alone; a hole is then put so that
        // its number, centred on its line, would run 1.3 mm into the letter, while its line (1.5 mm off the letter) does not touch it.
        let cut = CADDrawing.CutLine(from: [18, 0], to: [18, 50], look: [1, 0])
        let bare = try sheet(holes: [], cut: cut)
        let top = try #require(bare.placements.first { $0.side == .top })
        let letter = try letter(bare, far: 1)
        let across = (letter.high.x + 1.5 - top.low.x) / bare.scale.factor
        let sheet = try sheet(holes: [(across, 25, 1), (90, 25, 1)], cut: cut)
        let words = texts(sheet)
        let number = try #require(words.first { $0.text == CADSheet.written(across) && $0.box.low.y > top.high.y }, "the number of the hole over the view")
        #expect(!letter.overlaps(number.box), "the number \(number.box) stands on the letter \(letter)")
        #expect(words.contains { $0.text == "90" && $0.box.low.y > top.high.y }, "the other hole is written too")
    }

    @Test func aNumberRightOfAViewThatWouldStandOnTheLetterOfTheCutLeansAwayFromIt() throws {
        // The cut runs across the view at y = 25 and ends right of it; a hole is put so that its number, centred on its line, would run
        // 1.25 mm into the letter, with its line above the letter.
        let cut = CADDrawing.CutLine(from: [0, 25], to: [100, 25], look: [0, 1])
        let bare = try sheet(holes: [], cut: cut)
        let top = try #require(bare.placements.first { $0.side == .top })
        let letter = try letter(bare, far: 0)
        let up = (letter.high.y + 0.5 - top.low.y) / bare.scale.factor
        let sheet = try sheet(holes: [(40, up, 1), (60, 5, 1)], cut: cut)
        let words = texts(sheet)
        let number = try #require(words.first { $0.text == CADSheet.written(up) && $0.box.low.x > top.high.x }, "the height of the hole right of the view")
        #expect(!letter.overlaps(number.box), "the number \(number.box) stands on the letter \(letter)")
        #expect(words.contains { $0.text == "5" && $0.box.low.x > top.high.x }, "the other hole is written too")
    }

    @Test func aViewWithNoCutHasItsNumbersWhereTheyWereOver() throws {
        let holes: [(x: Double, y: Double, r: Double)] = [(20, 25, 1), (60, 25, 1)]
        let drawing = SheetFixtures.block(100, 50, 30, holes: holes)
        let plain = try SheetFixtures.sheet(drawing)
        let top = try #require(plain.placements.first { $0.side == .top })
        let twenty = try #require(texts(plain).first { $0.text == "20" && $0.box.low.y > top.high.y })
        #expect(abs((twenty.box.low.x + twenty.box.high.x) / 2 - (top.low.x + 20 * plain.scale.factor)) < 1e-9, "centred on its line: \(twenty.box)")
    }
}
