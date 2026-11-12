import Testing

@testable import CrucibleCAD

/// The hand numbers of `docs/research/2026-11-12-s10-life-note.md` §5 and §6.
@Suite struct CADEnvironmentRulesTests {
    private typealias Rules = CADEnvironmentRules

    @Test func steelLosesAsISO9224Says() {
        // The gates: 50 · 20^0.523 = 239.6 µm; past 20 years on along the slope there, 25 · (20^0.523 + 0.523 · 20^−0.477 · 30) = 213.7 µm.
        #expect(abs(Rules.loss(rate: 50e-6, years: 20, exponent: 0.523) * 1e6 - 239.6) < 0.05)
        #expect(abs(Rules.loss(rate: 25e-6, years: 50, exponent: 0.523) * 1e6 - 213.7) < 0.05)
        // Under 20 years the power alone: 50 · 10^0.523 = 166.7 µm.
        #expect(abs(Rules.loss(rate: 50e-6, years: 10, exponent: 0.523) * 1e6 - 166.72) < 0.01)
    }

    @Test func aClassReachesFromTheTopOfTheOneBelowToItsOwn() {
        func near(_ range: ClosedRange<Double>, _ low: Double, _ high: Double) -> Bool {
            abs(range.lowerBound - low * 1e-6) < 1e-15 && abs(range.upperBound - high * 1e-6) < 1e-15
        }
        // ISO 9223, µm a year in the first year, carbon steel and zinc.
        #expect(near(Rules.Corrosivity.c1.steelRate, 0, 1.3) && near(Rules.Corrosivity.c3.steelRate, 25, 50))
        #expect(near(Rules.Corrosivity.c5.steelRate, 80, 200) && near(Rules.Corrosivity.cx.steelRate, 200, 700))
        #expect(near(Rules.Corrosivity.c1.zincRate, 0, 0.1) && near(Rules.Corrosivity.c3.zincRate, 0.7, 2.1))
        #expect(near(Rules.Corrosivity.c4.zincRate, 2.1, 4.2) && near(Rules.Corrosivity.cx.zincRate, 8.4, 25))
        #expect(Rules.Corrosivity.c2 < .c3 && Rules.Corrosivity.c5 < .cx)
    }

    @Test func bareSteelOfAClassLosesARange() {
        // C3 for 20 years: 25 · 20^0.523 = 119.8 µm at least, 50 · 20^0.575 = 279.9 µm at most (§5: 0.12 to 0.24 mm, 0.28 with the upper b).
        let loss = Rules.steelLoss(in: .c3, years: 20, zinc: 0)
        #expect(abs(loss.lowerBound * 1e6 - 119.78) < 0.01 && abs(loss.upperBound * 1e6 - 279.94) < 0.01, "\(loss)")
    }

    @Test func aZincCoatLastsItsThicknessOverTheRate() {
        // §5: 85 µm of hot-dip zinc in C3 lasts 85 / 2.1 = 40.5 to 85 / 0.7 = 121.4 years; in C1 the least rate is nothing.
        let years = Rules.zincYears(85e-6, in: .c3)
        #expect(abs(years.lowerBound - 40.476) < 1e-3 && abs(years.upperBound - 121.429) < 1e-3, "\(years)")
        #expect(abs(Rules.zincYears(85e-6, in: .c1).lowerBound - 850) < 1e-6 && Rules.zincYears(85e-6, in: .c1).upperBound == .infinity)
    }

    @Test func steelUnderZincStartsToRustWhenTheCoatIsGone() {
        // 85 µm in C3 for 50 years: gone after 40.48 years at the most, so 50 · 9.524^0.575 = 182.7 µm; at the least it outlasts the 50.
        let loss = Rules.steelLoss(in: .c3, years: 50, zinc: 85e-6)
        #expect(loss.lowerBound == 0 && abs(loss.upperBound * 1e6 - 182.72) < 0.01, "\(loss)")
    }

    @Test func aThinnedWallKeepsTheSquareOfWhatIsLeft() {
        // 3 mm losing 0.25 mm from each face keeps (2.5 / 3)² of its margin; one that loses more than half from each face keeps none.
        #expect(abs(Rules.keptSafety(wall: 3e-3, loss: 0.25e-3) - 0.694444) < 1e-6)
        #expect(Rules.keptSafety(wall: 3e-3, loss: 1.6e-3) == 0 && Rules.keptSafety(wall: 3e-3, loss: 0) == 1)
    }

    @Test func aPlasticAgesTwiceAsFastForEachTenKelvin() {
        // §6 gates: 100 000 · 2^((60 − T)/10) hours, 400 000 at 40 °C and 25 000 at 80 °C.
        #expect(abs(Rules.halfLifeHours(celsius: 40, index: 60) - 400_000) < 1e-6)
        #expect(abs(Rules.halfLifeHours(celsius: 80, index: 60) - 25_000) < 1e-6)
    }

    @Test func metalsCreepFromTheirOwnTemperature() {
        #expect(Rules.creepFrom(.carbonSteel) == 370 && Rules.creepFrom(.stainlessSteel) == 425)
        #expect(Rules.creepFrom(.aluminium) == 100 && Rules.creepFrom(.titanium) == 300 && Rules.creepFrom(.abs) == nil)
    }

    @Test func theLessNobleOfTwoMetalsIsFlaggedInWetAir() {
        #expect(Rules.lessNoble(.aluminium, .carbonSteel, in: .c3) == .aluminium)
        #expect(Rules.lessNoble(.stainlessSteel, .carbonSteel, in: .c5) == .carbonSteel)
        #expect(Rules.lessNoble(.titanium, .aluminium, in: .c4) == .aluminium)
        // Alike, too dry, or no metal.
        #expect(Rules.lessNoble(.stainlessSteel, .titanium, in: .cx) == nil && Rules.lessNoble(.carbonSteel, .carbonSteel, in: .cx) == nil)
        #expect(Rules.lessNoble(.aluminium, .carbonSteel, in: .c2) == nil && Rules.lessNoble(.abs, .carbonSteel, in: .c5) == nil)
    }
}
