import Testing

@testable import CrucibleCAD

/// How much of its yield a material keeps when hot: the tables of the list, read between and beyond their rows; no FreeCAD.
@Suite struct CADHotStrengthTests {
    private func table(_ name: String) throws -> CADHotStrength { try #require(CADMaterials.named(name)?.hot) }

    private func share(_ name: String, _ celsius: Double) throws -> Double? { try table(name).share(atKelvin: celsius + 273.15) }

    @Test func everyTableStartsWholeAtRoomTemperatureAndNeverRises() throws {
        let tabled = CADMaterials.all.compactMap(\.hot)
        #expect(tabled.count == 4, "steel, stainless steel, aluminium and ABS have tables")
        for hot in tabled {
            #expect(hot.rows.first == CADHotStrength.Row(celsius: 20, share: 1) && !hot.source.isEmpty, "\(hot)")
            for (lower, higher) in zip(hot.rows, hot.rows.dropFirst()) {
                #expect(higher.celsius > lower.celsius && higher.share <= lower.share && higher.share >= 0, "\(lower) then \(higher)")
            }
        }
    }

    @Test func betweenTwoRowsTheShareIsAStraightLine() throws {
        // Steel: 1.00 at 100 C, 0.89 at 200 C; aluminium 0.79 at 200 C, 0.55 at 250 C; ABS (105 - T) / 85.
        #expect(abs(try #require(try share("steel", 150)) - 0.945) < 1e-12)
        #expect(abs(try #require(try share("aluminium", 225)) - 0.67) < 1e-12)
        #expect(abs(try #require(try share("ABS", 50)) - 55.0 / 85) < 1e-12)
        #expect(abs(try #require(try share("stainless steel", 350)) - 0.62) < 1e-12)
    }

    @Test func belowTheTableTheYieldIsWholeAndAboveItNothingIsSaid() throws {
        #expect(try share("steel", -40) == 1, "cold does not weaken it here")
        #expect(try share("steel", 900) == 0.05 && (try share("steel", 950)) == nil)
        #expect(try share("aluminium", 550) == 0, "6061-T6 keeps nothing at 550 C")
        #expect(try share("ABS", 80) != nil && (try share("ABS", 81)) == nil, "the estimate for ABS stops at 80 C")
    }

    @Test func titaniumAndAMaterialOfOnesOwnHaveNoTable() throws {
        #expect(CADMaterials.named("titanium")?.hot == nil)
        #expect(CADMaterial(name: "brass", youngs: 100e9, poisson: 0.34, density: 8500, yieldStrength: 200e6).hot == nil)
    }
}
