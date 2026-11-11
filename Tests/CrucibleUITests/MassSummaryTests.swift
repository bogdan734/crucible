import CrucibleCAD
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleCAD
@testable import CrucibleUI

/// What the window says of the mass of a part: from a measured solid and, when there is one, its material.
@Suite struct MassSummaryTests {
    private func ru(_ value: Double) -> String { value.formatted(.number.precision(.significantDigits(3)).locale(Locale(identifier: "ru_RU"))) }

    /// A block 100 × 60 × 40 mm measured for a density of 1 (m⁵): V (b² + c²) / 12 about each axis, the 100 mm side first.
    private static let block = CADResult(
        step: URL(fileURLWithPath: "/dev/null"), stl: URL(fileURLWithPath: "/dev/null"), volume: 2.4e-4,
        bounds: AABB(min: [0, 0, 0], max: [0.1, 0.06, 0.04]), valid: true, faces: 6, edges: 12, triangles: 12, looseSketches: [],
        massProperties: CADMassProperties(
            centerOfMass: [0.05, 0.03, 0.02], diagonal: [2.4e-4 * 0.0052 / 12, 2.4e-4 * 0.0116 / 12, 2.4e-4 * 0.0136 / 12]))

    @Test func aMaterialBringsTheMassAndTheMomentsInKilogramsAndGramMillimetres() throws {
        let steel = try #require(CADMaterials.named("steel"))
        // 7850 kg/m³ × 2.4e-4 m³ = 1.884 kg; the moments are m (b² + c²) / 12 = 8.164e-4 kg m² and so on, 1e9 g mm² to the kg m².
        #expect(MassSummary.lines(of: Self.block, material: steel) == [
            "Сталь: масса \(ru(1.884)) кг", "Центр масс \(ru(50)) · \(ru(30)) · \(ru(20)) мм",
            "Моменты инерции \(ru(8.164e5)) · \(ru(1.8212e6)) · \(ru(2.1352e6)) г·мм²",
        ])
    }

    @Test func aLightPartIsWeighedInGrams() throws {
        let plastic = try #require(CADMaterials.named("ABS"))
        // 1050 kg/m³ × 2.4e-4 m³ = 0.252 kg.
        #expect(MassSummary.lines(of: Self.block, material: plastic).first == "ABS-пластик: масса \(ru(252)) г")
    }

    @Test func withoutAMaterialThereIsTheCentreAndAHintForTheRest() {
        #expect(MassSummary.lines(of: Self.block, material: nil) == [
            "Центр масс \(ru(50)) · \(ru(30)) · \(ru(20)) мм", "Материал не выбран: с ним будут масса и моменты инерции",
        ])
    }
}
