import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// The fit of a diameter, "H7" or "k6", written after it on the sheet: given for a diameter, it goes after that diameter wherever the
/// sheet writes it, as a hole or as a circle seen end on.
@Suite struct CADSheetFitsTests {
    private func plate(holes: [(x: Double, y: Double, r: Double)], fits: [Double: String] = [:]) throws -> CADSheet {
        try CADSheet(SheetFixtures.block(100, 50, 6, holes: holes), title: "plate", date: SheetFixtures.day, paper: .a4, fits: fits)
    }

    @Test func aHoleOfADiameterThatHasAFitIsWrittenWithIt() throws {
        let holes: [(x: Double, y: Double, r: Double)] = [(20, 20, 4.7), (80, 20, 4.7), (50, 40, 3)]
        let sheet = try plate(holes: holes, fits: [9.4: "H7"])
        #expect(sheet.dimensions.contains("2× Ø9.4 H7") && sheet.dimensions.contains("Ø6"), "only the diameter that has a fit: \(sheet.dimensions)")
        let words = sheet.items.compactMap { item -> String? in if case .text(let text, _, _, _) = item { text } else { nil } }
        #expect(words.contains("2× Ø9.4 H7") && !words.contains("2× Ø9.4"), "on the sheet too: \(words)")
    }

    @Test func aDiameterWithoutAFitIsWrittenAsItWas() throws {
        let holes: [(x: Double, y: Double, r: Double)] = [(20, 20, 4.7)]
        let plain = try plate(holes: holes), unrelated = try plate(holes: holes, fits: [10: "H7", 9.41: "H7"])
        #expect(plain.dimensions.contains("Ø9.4") && !plain.dimensions.contains { $0.contains("H7") })
        #expect(unrelated.items == plain.items, "a fit for another diameter changes nothing")
    }

    @Test func aDiameterMatchesItsFitToTheHundredthOfAMillimetre() throws {
        let holes: [(x: Double, y: Double, r: Double)] = [(20, 20, 4.7)]
        #expect(try plate(holes: holes, fits: [9.4000001: "H7"]).dimensions.contains("Ø9.4 H7"))
        #expect(try plate(holes: holes, fits: [9.404: "H7"]).dimensions.contains("Ø9.4 H7"), "within half a hundredth")
        #expect(try !plate(holes: holes, fits: [9.406: "H7"]).dimensions.contains { $0.contains("H7") }, "a hundredth off is another diameter")
    }

    @Test func aCircleSeenEndOnIsWrittenWithItsFitToo() throws {
        // A shaft end 20 across drawn as one arc of 300 degrees (a keyway takes the rest).
        let view = CADDrawing.View(
            side: .front, visible: SheetFixtures.rectangle([0, 0], [30, 30]), smooth: [], hidden: [],
            arcs: [CADDrawing.Arc(centre: [15, 15], radius: 10, middle: 0, span: 300)])
        let sheet = try CADSheet(CADDrawing(views: [view]), title: "shaft", date: SheetFixtures.day, paper: .a4, fits: [20: "k6"])
        #expect(sheet.dimensions.contains("Ø20 k6"), "\(sheet.dimensions)")
    }
}
