import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// Where the holes stand: ordinates from the lower left corner of the view, since the sizes of the holes alone do not say. Drawings
/// are made by hand, as in `CADSheetTests`: a plate 100 × 50 × 6 mm unless it says otherwise.
@Suite struct CADSheetOrdinateTests {
    private func sheet(_ holes: [(x: Double, y: Double, r: Double)], size: (Double, Double, Double) = (100, 50, 6)) throws -> CADSheet {
        try CADSheet(SheetFixtures.block(size.0, size.1, size.2, holes: holes), title: "plate", date: SheetFixtures.day)
    }

    private func words(_ sheet: CADSheet) -> [(text: String, at: SIMD2<Double>)] {
        sheet.items.compactMap { if case .text(let text, let at, _, _) = $0 { (text, at) } else { nil } }
    }

    private func lines(_ sheet: CADSheet) -> [[SIMD2<Double>]] {
        sheet.items.compactMap { if case .polyline(let points, .dimension) = $0 { points } else { nil } }
    }

    @Test func holesOffTheMiddleAreLocatedByOrdinatesFromTheCornerOfTheView() throws {
        let plate = try sheet([(10, 10, 3), (90, 10, 3), (90, 40, 3), (10, 40, 3)])
        #expect(plate.dimensions == ["100", "6", "50", "4× Ø6", "0", "10", "90", "0", "10", "40"], "\(plate.dimensions)")
        let top = try #require(plate.placements.first { $0.side == .top })
        let factor = plate.scale.factor
        // How far across: the number stands over the view, on the end of a line that runs up to it from the hole.
        for value in [0.0, 10, 90] {
            let across = top.low.x + value * factor
            let number = try #require(words(plate).first { $0.text == CADSheet.written(value) && abs($0.at.x - across) < 1e-9 }, "\(value) across")
            #expect(number.at.y > top.high.y, "\(number)")
            #expect(
                lines(plate).contains { $0.count == 2 && abs($0[0].x - across) < 1e-9 && abs($0[1].x - across) < 1e-9 && $0[1].y > top.high.y && $0[1].y < number.at.y },
                "a line up to \(value)")
        }
        // How far up: the number stands right of the view, level with its hole, on the end of a line that runs right to it.
        for value in [0.0, 10, 40] {
            let level = top.low.y + value * factor
            let number = try #require(words(plate).first { $0.text == CADSheet.written(value) && $0.at.x > top.high.x }, "\(value) up")
            #expect(abs(number.at.y + 3.5 / 2 - level) < 1e-9, "\(number)")
            #expect(
                lines(plate).contains { $0.count == 2 && abs($0[0].y - level) < 1e-9 && abs($0[1].y - level) < 1e-9 && $0[1].x > top.high.x && $0[1].x < number.at.x },
                "a line right to \(value)")
        }
    }

    @Test func aHoleOnTheMiddleLineOfTheViewIsLocatedByTheOtherAxisOnly() throws {
        let row = try sheet([(20, 25, 3), (40, 25, 3), (60, 25, 3), (80, 25, 3)])
        #expect(row.dimensions == ["100", "6", "50", "4× Ø6", "0", "20", "40", "60", "80"], "\(row.dimensions)")
        // The middle one is on both middle lines and is written nowhere.
        let column = try sheet([(50, 10, 3), (50, 25, 3), (50, 40, 3)])
        #expect(column.dimensions == ["100", "6", "50", "3× Ø6", "0", "10", "40"], "\(column.dimensions)")
    }

    @Test func aHoleAtTheMiddleOfTheViewNeedsNoPosition() throws {
        let bored = try sheet([(50, 25, 3)])
        #expect(bored.dimensions == ["100", "6", "50", "Ø6"], "\(bored.dimensions)")
    }

    @Test func aBoltCircleIsLocatedByItsCentreAndNotHoleByHole() throws {
        var ring: [(x: Double, y: Double, r: Double)] = []
        for index in 0..<6 {
            let angle = Double(index) * Double.pi / 3
            ring.append((x: 40 + 35 * cos(angle), y: 50 + 35 * sin(angle), r: 4.5))
        }
        let flange = try sheet(ring, size: (100, 100, 10))
        #expect(flange.dimensions == ["100", "10", "100", "6× Ø9", "Ø70", "0", "40"], "the centre is 40 across and on the middle line up: \(flange.dimensions)")
    }

    @Test func numbersThatWouldRunIntoEachOtherLeanAwayFromTheirLinesOnOneRow() throws {
        let close = try sheet([(20, 10, 1), (24, 10, 1), (28, 10, 1)])
        #expect(close.dimensions == ["100", "6", "50", "3× Ø2", "0", "20", "24", "28", "0", "10"], "\(close.dimensions)")
        let top = try #require(close.placements.first { $0.side == .top })
        func number(_ text: String, across value: Double) throws -> (at: SIMD2<Double>, anchor: CADSheet.Anchor) {
            let line = top.low.x + value * close.scale.factor
            let found = close.items.compactMap { item -> (SIMD2<Double>, CADSheet.Anchor)? in
                if case .text(let word, let at, _, let anchor) = item, word == text, abs(at.x - line) < 1.5 { (at, anchor) } else { nil }
            }
            return try #require(found.first, "\(text) near \(line)")
        }
        // 20, 24 and 28 are 4 mm apart and two figures wide: the outer two lean outwards, the middle one is over its line.
        let (first, second, third) = (try number("20", across: 20), try number("24", across: 24), try number("28", across: 28))
        #expect(first.anchor == .right && second.anchor == .centre && third.anchor == .left, "\(first) \(second) \(third)")
        #expect(abs(first.at.y - second.at.y) < 1e-9 && abs(third.at.y - second.at.y) < 1e-9, "one row: \(first) \(second) \(third)")
    }

    @Test func theNumbersOfTheViewAtTheTopStayInsideTheFrame() throws {
        // Five holes 2 mm apart cannot be parted on one row, and a second row would stand outside the frame over the view at the top.
        let view = CADDrawing.View(
            side: .front, visible: SheetFixtures.rectangle([0, 0], [100, 40]) + [20.0, 22, 24, 26, 28].map { .circle(centre: [$0, 10], radius: 0.5) },
            smooth: [], hidden: [])
        let crowded = try CADSheet(CADDrawing(views: [view]), title: "bar", date: SheetFixtures.day)
        let tops = words(crowded).filter { $0.at.x < 100 }.map { $0.at.y + 3.5 }
        #expect(tops.allSatisfy { $0 <= CADSheet.Paper.a4.frameBox.high.y - 2 + 1e-9 }, "\(tops)")
    }

    /// 250 mm across takes 272 of the 277 mm at 1:1 with no room for the numbers of a hole's height, which stand right of the view.
    @Test func theRoomForTheNumbersIsKeptRightOfTheLastColumnOnlyWhenThereAreHeightsToWrite() throws {
        func front(hole: SIMD2<Double>) throws -> CADSheet {
            let view = CADDrawing.View(
                side: .front, visible: SheetFixtures.rectangle([0, 0], [250, 40]) + [.circle(centre: hole, radius: 3)], smooth: [], hidden: [])
            return try CADSheet(CADDrawing(views: [view]), title: "bar", date: SheetFixtures.day)
        }
        #expect(try front(hole: [125, 20]).scale.label == "1:1", "a hole on the middle needs nothing written")
        let off = try front(hole: [30, 12])
        #expect(off.scale.label == "1:2", "\(off.scale.label)")
    }
}
