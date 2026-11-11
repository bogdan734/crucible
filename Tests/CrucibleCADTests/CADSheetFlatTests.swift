import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// A flat pattern put on paper: the blank with its holes and bend lines, its sizes, and the sheet's frame and title block.
@Suite struct CADSheetFlatTests {
    private let date = SheetFixtures.day

    /// A 100 × 80 mm blank, its lower edge a strip of 20 mm under the sheet, with a round hole of 10 mm across and a bend line
    /// 3 mm below the sheet's edge, as the engine gives them: the outline closed, its first corner again at the end.
    private func pattern(
        width: Double = 100, height: Double = 80, holes: [CADDrawing.Stroke] = [.circle(centre: [30, 30], radius: 5)], raised: Bool = true
    ) -> CADFlatPattern {
        CADFlatPattern(
            outline: [[0, -20], [width, -20], [width, height - 20], [0, height - 20], [0, -20]], holes: holes,
            bends: [CADFlatPattern.Bend(from: [0, -3], to: [width, -3], angle: 90, radius: 2, raised: raised)], thickness: 2, k: 0.44)
    }

    private func polylines(_ sheet: CADSheet, _ style: CADSheet.Style) -> [[SIMD2<Double>]] {
        sheet.items.compactMap { item in
            if case .polyline(let points, style) = item { points } else { nil }
        }
    }

    private func texts(_ sheet: CADSheet) -> [String] {
        sheet.items.compactMap { item in
            if case .text(let text, _, _, _) = item { text } else { nil }
        }
    }

    @Test func theBlankStandsAtTheLargestScaleOfTheSeriesThatFitsItsRoom() throws {
        for (width, height, scale) in [(100.0, 80.0, "1:1"), (20, 10, "10:1"), (600, 300, "1:4")] {
            let sheet = try CADSheet(pattern(width: width, height: height, holes: []), title: "Bracket", date: date)
            let outline = try #require(polylines(sheet, .visible).first { $0.count == 5 })
            let size = outline.dropFirst().reduce(outline[0]) { simd_max($0, $1) } - outline.dropFirst().reduce(outline[0]) { simd_min($0, $1) }
            #expect(sheet.scale.label == scale, "\(width) × \(height): \(sheet.scale.label)")
            #expect(abs(size.x - width * sheet.scale.factor) < 1e-9 && abs(size.y - height * sheet.scale.factor) < 1e-9, "\(size)")
        }
    }

    @Test func theSizesAreWrittenAcrossAndUpThenTheDiameterOfEachRoundHole() throws {
        let sheet = try CADSheet(pattern(), title: "Bracket", date: date)
        // The hole stands 30 across and 50 up from the corner of the blank, which is written after its diameter.
        #expect(sheet.dimensions == ["100", "80", "Ø10", "0", "30", "0", "50"], "\(sheet.dimensions)")
        #expect(sheet.placements.isEmpty)
        let written = texts(sheet)
        #expect(written.contains("100") && written.contains("80") && written.contains("Ø10") && written.contains("Bracket"))
    }

    @Test func aRoundHoleOffTheMiddleIsLocatedByOrdinatesOverAndRightOfTheBlank() throws {
        let sheet = try CADSheet(pattern(), title: "Bracket", date: date)
        let outline = try #require(polylines(sheet, .visible).first { $0.count == 5 })
        let corner = try #require(outline.min { $0.x + $0.y < $1.x + $1.y }), top = outline.map(\.y).max() ?? 0, right = outline.map(\.x).max() ?? 0
        let factor = sheet.scale.factor
        let words = sheet.items.compactMap { item -> (String, SIMD2<Double>)? in
            if case .text(let text, let at, _, _) = item { (text, at) } else { nil }
        }
        let across = try #require(words.first { $0.0 == "30" }, "30 across")
        #expect(abs(across.1.x - (corner.x + 30 * factor)) < 1e-9 && across.1.y > top, "\(across)")
        let up = try #require(words.first { $0.0 == "50" }, "50 up")
        #expect(abs(up.1.y + 3.5 / 2 - (corner.y + 50 * factor)) < 1e-9 && up.1.x > right, "\(up)")
        #expect(words.allSatisfy { $0.1.x < 287 && $0.1.y < 200 }, "everything stays inside the frame")
    }

    /// 230 mm across takes 230 of the 239 mm of the room at 1:1; the numbers of a hole's height need 11 mm more.
    @Test func theRoomForTheNumbersOfHeightsIsKeptRightOfTheBlankOnlyWhenThereAreHeightsToWrite() throws {
        let plain = try CADSheet(pattern(width: 230, holes: [.circle(centre: [115, 20], radius: 5)]), title: "Bracket", date: date)
        #expect(plain.scale.label == "1:1", "a hole at the middle of the blank needs nothing written: \(plain.dimensions)")
        let off = try CADSheet(pattern(width: 230, holes: [.circle(centre: [30, 30], radius: 5)]), title: "Bracket", date: date)
        #expect(off.scale.label == "1:2", "\(off.scale.label)")
    }

    @Test func theTitleBlockCarriesTheScaleAndTheSheetsThicknessAndKAreNoted() throws {
        let sheet = try CADSheet(pattern(), title: "Bracket", date: date)
        let written = texts(sheet)
        #expect(written.contains("1:1") && written.contains("2023-11-14"), "\(written)")
        #expect(written.contains { $0.contains("2 mm") && $0.contains("0.44") }, "\(written)")
    }

    @Test func aRoundHoleKeepsItsPlaceOnTheBlankAndGetsCentreLines() throws {
        let sheet = try CADSheet(pattern(), title: "Bracket", date: date)
        let outline = try #require(polylines(sheet, .visible).first { $0.count == 5 })
        let circles = sheet.items.compactMap { item -> (SIMD2<Double>, Double)? in
            if case .circle(let centre, let radius, .visible) = item { (centre, radius) } else { nil }
        }
        let hole = try #require(circles.first)
        let factor = sheet.scale.factor
        #expect(circles.count == 1 && abs(hole.1 - 5 * factor) < 1e-9)
        // The blank's lower left corner is (0, -20), so the hole stands 30 across and 50 up from it.
        let corner = try #require(outline.min { $0.x + $0.y < $1.x + $1.y })
        #expect(simd_distance(hole.0 - corner, [30 * factor, 50 * factor]) < 1e-9, "\(hole.0 - corner)")
        #expect(polylines(sheet, .centre).count == 2)
    }

    @Test func aHoleThatIsNotRoundIsDrawnAsItsOutline() throws {
        let slot: [SIMD2<Double>] = [[20, 20], [30, 20], [30, 26], [20, 26], [20, 20]]
        let sheet = try CADSheet(pattern(holes: [.line(slot)]), title: "Bracket", date: date)
        let lines = polylines(sheet, .visible)
        #expect(lines.contains { $0.count == 5 && abs(($0[2] - $0[0]).x - 10 * sheet.scale.factor) < 1e-9 }, "\(lines.map(\.count))")
        #expect(sheet.dimensions == ["100", "80"], "a slot gets no diameter: \(sheet.dimensions)")
    }

    @Test func aBendLineHasAStyleOfItsOwnAndIsLabelledWithItsDirectionAngleAndRadius() throws {
        let sheet = try CADSheet(pattern(), title: "Bracket", date: date)
        let outline = try #require(polylines(sheet, .visible).first { $0.count == 5 })
        let bends = polylines(sheet, .bend)
        let bend = try #require(bends.first)
        let factor = sheet.scale.factor
        #expect(bends.count == 1 && bend.count == 2)
        #expect(abs(bend[0].y - (outline[0].y + 17 * factor)) < 1e-9 && abs(bend[1].y - bend[0].y) < 1e-9, "\(bend)")
        #expect(abs((bend[1].x - bend[0].x) - 100 * factor) < 1e-9)
        #expect(texts(sheet).contains("UP 90° R2"), "\(texts(sheet))")
        let away = try CADSheet(pattern(raised: false), title: "Bracket", date: date)
        #expect(texts(away).contains("DOWN 90° R2"), "\(texts(away))")
    }

    @Test func aBendLineIsDashedInSVGAndOnItsOwnLayerInDXF() throws {
        let sheet = try CADSheet(pattern(holes: []), title: "Bracket", date: date)
        #expect(sheet.svg().contains("stroke-dasharray=\"8 1.5 1 1.5\""))
        let dxf = sheet.dxf()
        let lines = dxf.split(separator: "\n").map(String.init)
        let layers = zip(lines, lines.dropFirst()).filter { $0.0 == "2" }.map(\.1)
        #expect(layers.contains("BEND"), "\(layers)")
        #expect(zip(lines, zip(lines.dropFirst(), zip(lines.dropFirst(2), lines.dropFirst(3)))).contains { $0.0 == "0" && $0.1.0 == "LINE" && $0.1.1.0 == "8" && $0.1.1.1 == "BEND" })
        #expect(dxf.contains("UP 90%%d R2"), "a degree sign is %%d in a DXF text")
    }

    @Test func everyWriterTakesAFlatSheet() throws {
        let sheet = try CADSheet(pattern(), title: "Bracket", date: date)
        for format in CADSheet.Format.allCases { #expect(try sheet.data(as: format).count > 100, "\(format)") }
        #expect(try sheet.data(as: .pdf).starts(with: Data("%PDF".utf8)))
    }

    @Test func aBlankTooBigForTheSmallestScaleIsRefusedAsAFlatPattern() {
        #expect(throws: CADSheetError.blankDoesNotFit) {
            try CADSheet(pattern(width: 2_000_000, height: 1_000_000, holes: []), title: "Huge", date: date)
        }
        #expect(String(describing: CADSheetError.blankDoesNotFit).contains("flat pattern"))
    }
}
