import CoreGraphics
import Foundation
import PDFKit
import Testing
import simd

@testable import CrucibleCAD

/// The paper a sheet is drawn on: A4 across as it always was, and the larger A3 and A2, which an assembly with a long list of parts is
/// drawn on.
@Suite struct CADSheetPaperTests {
    private func part() -> CADDrawing.View {
        CADDrawing.View(side: .front, visible: [.line([[0, 0], [250, 0], [250, 180], [0, 180], [0, 0]])], smooth: [], hidden: [])
    }

    private func bill(_ count: Int) -> [CADDrawing.BillLine] { (0..<count).map { CADDrawing.BillLine(name: "Part \($0 + 1)", count: 1) } }

    private func sheet(lines: Int = 0, on paper: CADSheet.Paper? = nil) throws -> CADSheet {
        try CADSheet(CADDrawing(views: [part()], bill: bill(lines)), title: "Unit", paper: paper)
    }

    private func words(_ sheet: CADSheet) -> [String] {
        sheet.items.compactMap { item in
            if case .text(let text, _, _, _) = item { text } else { nil }
        }
    }

    @Test func theSheetsOfTheSeriesAreAsLargeAsTheirNamesSay() {
        #expect(CADSheet.Paper.a4.size == [297, 210] && CADSheet.Paper.a3.size == [420, 297] && CADSheet.Paper.a2.size == [594, 420])
        #expect(CADSheet.Paper.all.map(\.name) == ["A4", "A3", "A2"])
        #expect(CADSheet.Paper.named("a3") == .a3 && CADSheet.Paper.named("A2") == .a2 && CADSheet.Paper.named("A5") == nil)
    }

    @Test func a4HasTheFrameTheTitleBlockAndTheRoomItAlwaysHad() {
        let paper = CADSheet.Paper.a4
        #expect(paper.frameBox.low == [10, 10] && paper.frameBox.high == [287, 200])
        #expect(paper.titleBlock.low == [167, 10] && paper.titleBlock.high == [287, 34])
        #expect(paper.area.low == [10, 34] && paper.area.high == [287, 190])
        #expect(paper.listRows == 12)
    }

    @Test func aLargerPaperHasTheFrameTenMillimetresInTheTitleBlockInItsCornerAndRoomForALongerList() {
        let paper = CADSheet.Paper.a3
        #expect(paper.frameBox.low == [10, 10] && paper.frameBox.high == [410, 287])
        #expect(paper.titleBlock.low == [290, 10] && paper.titleBlock.high == [410, 34])
        #expect(paper.area.low == [10, 34] && paper.area.high == [410, 277])
        #expect(CADSheet.Paper.a3.listRows == 24 && CADSheet.Paper.a2.listRows == 40)
    }

    @Test func theSmallestPaperThatHoldsTheListIsChosenWhenNoneIsAskedFor() throws {
        let papers = try [0, 1, 12, 13, 24, 25, 40, 41].map { try sheet(lines: $0).paper.name }
        #expect(papers == ["A4", "A4", "A4", "A3", "A3", "A2", "A2", "A2"], "\(papers)")
    }

    @Test func aPaperAskedForIsUsedWhateverTheListHolds() throws {
        let crowded = try sheet(lines: 13, on: .a4)
        #expect(crowded.paper == .a4 && words(crowded).contains("… 2 more"), "eleven lines and the one that says how many are left out")
        let roomy = try sheet(lines: 3, on: .a3)
        #expect(roomy.paper == .a3 && !words(roomy).contains { $0.hasSuffix("more") })
        let all = try sheet(lines: 13)
        #expect(words(all).contains("Part 13") && !words(all).contains { $0.hasSuffix("more") }, "on A3 the list holds every line")
    }

    @Test func theFrameAndTheTitleBlockStandOnTheirOwnPaper() throws {
        let sheet = try sheet(lines: 13)
        let frame = sheet.items.compactMap { item -> [SIMD2<Double>]? in
            if case .polyline(let points, .frame) = item { points } else { nil }
        }
        #expect(frame.count == 1 && frame[0][0] == [10, 10] && frame[0][2] == [410, 287], "\(frame)")
        let block = sheet.items.compactMap { item -> [SIMD2<Double>]? in
            if case .polyline(let points, .title) = item, points.count == 5 { points } else { nil }
        }
        #expect(block.contains { $0[0] == [290, 10] && $0[2] == [410, 34] }, "the title block stands in the corner of A3: \(block)")
        let day = words(sheet).filter { $0 == "Unit" }
        #expect(day.count == 1, "the name of the sheet is in the title block once")
    }

    @Test func theViewsAreDrawnLargerOnALargerPaper() throws {
        let small = try sheet(on: .a4), large = try sheet(on: .a3)
        #expect(large.scale.factor > small.scale.factor, "\(small.scale.label) on A4, \(large.scale.label) on A3")
    }

    @Test func theWritersSizeThePageToThePaper() throws {
        let sheet = try sheet(lines: 13)
        let document = try #require(PDFDocument(data: try sheet.pdf()))
        let page = try #require(document.page(at: 0)).bounds(for: .mediaBox)
        #expect(abs(page.width - 420 * 72 / 25.4) < 0.01 && abs(page.height - 297 * 72 / 25.4) < 0.01, "\(page)")
        let svg = String(decoding: try sheet.data(as: .svg), as: UTF8.self)
        #expect(svg.contains("width=\"420mm\" height=\"297mm\"") && svg.contains("viewBox=\"0 0 420 297\""), "\(svg.prefix(300))")
        let picture = try sheet.image(width: 840)
        #expect(picture.width == 840 && picture.height == 594, "\(picture.width) x \(picture.height)")
    }

    @Test func aSecondRowOfNumbersOverAViewNeedsRoomAboveItInTheFrameOfItsPaper() {
        // The top of this view is at 260 mm: A3 has a frame that runs to 287, A4 one that ends at 200.
        let view = CADDrawing.View(side: .front, visible: SheetFixtures.rectangle([0, 0], [100, 40]), smooth: [], hidden: [])
        func placed(on paper: CADSheet.Paper) -> CADSheet.Placed {
            CADSheet.Placed(view: view, bounds: view.bounds, scale: .init(drawing: 1, part: 1), origin: [100, 220], paper: paper)
        }
        #expect(CADSheet.levels(axis: 0, view: placed(on: .a3), step: 4.7, widest: 2) == 2, "room for a second row on A3")
        #expect(CADSheet.levels(axis: 0, view: placed(on: .a4), step: 4.7, widest: 2) == 1, "none on A4")
    }

    @Test func aNoteMayStandWhereTheFrameOfItsPaperAllowsAndNotBeyond() {
        // A note of 15 mm wide at the right, its leader 10 mm long: inside the frame of A3, which runs to 410, and outside that of A4, 287.
        let note = CADSheet.Note(items: [], line: [[380, 150], [390, 150]], text: CADSheet.Box(low: [391, 145], high: [406, 155]))
        #expect(CADSheet.Clearance([], on: .a3).cost(of: note) == 0, "it stands inside the frame of A3")
        #expect(CADSheet.Clearance([], on: .a4).cost(of: note) >= 1000, "and is off the room of A4")
        let corner = CADSheet.Note(items: [], line: [[320, 20], [330, 20]], text: CADSheet.Box(low: [331, 15], high: [346, 25]))
        #expect(CADSheet.Clearance([], on: .a3).cost(of: corner) >= 1000, "the title block of A3 stands from 290 to 410, 10 to 34")
    }

    @Test func aPartThatDoesNotFitSaysWhichPaperItDoesNotFit() throws {
        let huge = CADDrawing.View(side: .front, visible: [.line([[0, 0], [3_000_000, 0], [3_000_000, 100], [0, 0]])], smooth: [], hidden: [])
        for paper in [CADSheet.Paper.a4, .a3] {
            do {
                _ = try CADSheet(CADDrawing(views: [huge]), title: "t", paper: paper)
                Issue.record("a part 3 km long does not fit \(paper.name)")
            } catch let error as CADSheetError {
                #expect(error == .doesNotFit(paper), "\(error)")
                let size = paper == .a4 ? "297 × 210" : "420 × 297"
                #expect("\(error)".contains("a sheet of \(size) mm"), "\(error)")
            }
        }
    }
}
