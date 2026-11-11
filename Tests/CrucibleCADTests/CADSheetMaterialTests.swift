import Foundation
import Testing
import simd

@testable import CrucibleCAD

/// What the part is made of and what it weighs, in the title block beside the scale and the date: written when the drawing has both a
/// material and a volume, and the block is as it was when it has not. Drawings are made by hand, as in `CADSheetTests`.
@Suite struct CADSheetMaterialTests {
    private func material(_ name: String) throws -> CADMaterial { try #require(CADMaterials.named(name), "no material called \(name)") }

    /// A block seen from the usual sides, of `volume` mm³ and made of `material` when they are given.
    private func sheet(volume: Double?, material: CADMaterial?) throws -> CADSheet {
        var drawing = SheetFixtures.block(40, 20, 10)
        drawing.volume = volume
        drawing.material = material
        return try SheetFixtures.sheet(drawing)
    }

    private func texts(_ sheet: CADSheet) -> [String] {
        sheet.items.compactMap { item in
            if case .text(let text, _, _, _) = item { text } else { nil }
        }
    }

    private func written(_ sheet: CADSheet, _ words: String) throws -> (at: SIMD2<Double>, height: Double) {
        let found = sheet.items.compactMap { item -> (SIMD2<Double>, Double)? in
            if case .text(words, let at, let height, _) = item { (at, height) } else { nil }
        }
        return try #require(found.first, "\(words) is not written: \(texts(sheet))")
    }

    @Test func aMassIsWrittenToThreeFiguresInGramsUnderAKilogramAndInKilogramsAbove() {
        let cases: [(kilograms: Double, text: String)] = [
            (0.62, "620 g"), (0.0625, "62.5 g"), (0.00785, "7.85 g"), (7.8e-6, "0.008 g"), (0.9994, "999 g"), (0.9996, "1 kg"),
            (1.234, "1.23 kg"), (12.345, "12.3 kg"), (123.4, "123 kg"), (1234.4, "1234 kg"), (0, "0 g"),
        ]
        for (kilograms, text) in cases { #expect(CADSheet.written(mass: kilograms) == text, "\(kilograms) kg is written \(CADSheet.written(mass: kilograms))") }
    }

    @Test func aPartOfKnownMaterialAndVolumeHasBothInItsTitleBlock() throws {
        // 100 × 100 × 100 mm of steel is a litre of 7850 kg/m³.
        let cube = try sheet(volume: 1e6, material: try material("steel"))
        #expect(texts(cube).contains("Material") && texts(cube).contains("steel"), "\(texts(cube))")
        #expect(texts(cube).contains("Mass") && texts(cube).contains("7.85 kg"), "\(texts(cube))")
        let chip = try sheet(volume: 1000, material: try material("aluminium"))
        #expect(texts(chip).contains("2.7 g"), "1 cm³ of aluminium: \(texts(chip))")
    }

    @Test func theCellsAreInOrderScaleUnitsMaterialMassDate() throws {
        let part = try sheet(volume: 8000, material: try material("steel"))
        let captions = texts(part).filter { ["Scale", "Units", "Material", "Mass", "Date"].contains($0) }
        #expect(captions == ["Scale", "Units", "Material", "Mass", "Date"], "\(captions)")
        let places = try captions.map { try written(part, $0).at.x }
        #expect(places == places.sorted() && Set(places).count == 5, "left to right: \(places)")
    }

    @Test func aPartWithoutAMaterialKeepsTheTitleBlockAsItWas() throws {
        let plain = try sheet(volume: 8000, material: nil)
        #expect(!texts(plain).contains("Material") && !texts(plain).contains("Mass"), "a volume alone weighs nothing: \(texts(plain))")
        let places = try ["Scale", "Units", "Date"].map { try written(plain, $0).at.x - CADSheet.Paper.a4.titleBlock.low.x }
        #expect(places == [2, 42, 82], "three cells of 40 mm: \(places)")
    }

    @Test func aMaterialWithoutAVolumeWritesNothingMore() throws {
        let unweighed = try sheet(volume: nil, material: try material("steel"))
        #expect(!texts(unweighed).contains("Material") && !texts(unweighed).contains("Mass"), "\(texts(unweighed))")
        let hollow = try sheet(volume: 0, material: try material("steel"))
        #expect(!texts(hollow).contains("Mass"), "a part with no volume has no mass: \(texts(hollow))")
    }

    @Test func whatIsWrittenInTheCellsStaysInsideThem() throws {
        // The longest name and a mass of four figures: 157 litres of stainless steel.
        let heavy = try sheet(volume: 1.57e8, material: try material("stainless steel"))
        #expect(texts(heavy).contains("1256 kg"), "\(texts(heavy))")
        let low = CADSheet.Paper.a4.titleBlock.low, high = CADSheet.Paper.a4.titleBlock.high
        let dividers = heavy.items.compactMap { item -> Double? in
            if case .polyline(let points, .title) = item, points.count == 2, points[0].x == points[1].x, points[0].y == low.y { points[0].x } else { nil }
        }
        #expect(dividers.count == 4, "four lines between five cells: \(dividers)")
        for case .text(let words, let at, let height, .left) in heavy.items where at.y < low.y + 8 {
            let right = (dividers + [high.x]).filter { $0 > at.x }.min() ?? high.x
            #expect(at.x + Double(words.count) * 0.8 * height <= right, "\(words) runs out of its cell")
        }
    }

    @Test func aLongNameIsWrittenSmallerAndAVeryLongOneIsCutShort() throws {
        let short = try written(try sheet(volume: 8000, material: try material("steel")), "steel")
        #expect(short.height == CADSheet.textHeight)
        let stainless = try written(try sheet(volume: 8000, material: try material("stainless steel")), "stainless steel")
        #expect(stainless.height < CADSheet.textHeight, "smaller letters for fifteen: \(stainless.height)")
        let odd = CADMaterial(name: String(repeating: "x", count: 30), youngs: 1e9, poisson: 0.3, density: 1000, yieldStrength: 1e6)
        let cut = try #require(texts(try sheet(volume: 8000, material: odd)).first { $0.hasPrefix("xx") })
        #expect(cut.hasSuffix("…") && cut.count == 15, "cut short: \(cut)")
    }
}
