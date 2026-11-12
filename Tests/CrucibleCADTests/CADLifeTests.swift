import Testing

@testable import CrucibleCAD

/// What the air and the years do to one part, put together from the rules.
@Suite struct CADLifeTests {
    private func material(_ name: String) -> CADMaterial {
        guard let found = CADMaterials.named(name) else { preconditionFailure("no \(name)") }
        return found
    }

    @Test func bareSteelThinsAndItsMarginFallsByTheSquare() {
        // A 3 mm wall in C3 for 20 years loses 119.8 to 279.9 µm from each face: 2.440 to 2.760 mm are left, and a margin of 2 falls to
        // 2 · (2.440 / 3)² = 1.323 to 2 · (2.760 / 3)² = 1.693.
        let life = CADLife.of(
            material("steel"), in: CADEnvironment(corrosivity: .c3, years: 20), celsius: 20, wall: 3e-3, safetyFactor: 2, stress: 100e6, cycled: false)
        guard let loss = life.loss, let left = life.wallLeft, let margin = life.safetyFactor else {
            Issue.record("no loss: \(life)")
            return
        }
        #expect(abs(loss.lowerBound * 1e6 - 119.78) < 0.01 && abs(loss.upperBound * 1e6 - 279.94) < 0.01)
        #expect(abs(left.lowerBound * 1e3 - 2.4401) < 1e-4 && abs(left.upperBound * 1e3 - 2.7604) < 1e-4, "\(left)")
        #expect(abs(margin.lowerBound - 1.3232) < 1e-4 && abs(margin.upperBound - 1.6933) < 1e-4, "\(margin)")
        #expect(life.flags.isEmpty && life.zincYears == nil && life.halfLifeHours == nil)
    }

    @Test func aZincCoatOnSteelIsCounted() {
        let life = CADLife.of(
            material("steel"), in: CADEnvironment(corrosivity: .c3, years: 50, zinc: 85e-6), celsius: 20, wall: nil, safetyFactor: nil, stress: nil,
            cycled: false)
        #expect(abs((life.zincYears?.lowerBound ?? 0) - 40.476) < 1e-3 && abs((life.loss?.upperBound ?? 0) * 1e6 - 182.72) < 0.01)
        #expect(life.wallLeft == nil && life.safetyFactor == nil)
    }

    @Test func otherMetalsPitAndStainlessCracksNearSalt() {
        let salt = CADEnvironment(corrosivity: .c4, years: 20)
        let stainless = CADLife.of(material("stainless steel"), in: salt, celsius: 20, wall: 3e-3, safetyFactor: 2, stress: nil, cycled: false)
        #expect(stainless.flags == [.pits, .salt] && stainless.loss == nil && stainless.safetyFactor == nil)
        let mild = CADLife.of(material("stainless steel"), in: CADEnvironment(corrosivity: .c3, years: 20), celsius: 20, wall: nil, safetyFactor: nil, stress: nil, cycled: false)
        #expect(mild.flags == [.pits])
        #expect(CADLife.of(material("aluminium"), in: salt, celsius: 20, wall: nil, safetyFactor: nil, stress: nil, cycled: false).flags == [.pits])
    }

    @Test func aHotMetalCreeps() {
        let air = CADEnvironment(corrosivity: .c1, years: 10)
        let hot = CADLife.of(material("aluminium"), in: air, celsius: 150, wall: nil, safetyFactor: nil, stress: nil, cycled: false)
        #expect(hot.flags.contains(.creep(from: 100)) && hot.celsius == 150)
        #expect(!CADLife.of(material("aluminium"), in: air, celsius: 90, wall: nil, safetyFactor: nil, stress: nil, cycled: false).flags.contains(.creep(from: 100)))
        #expect(CADLife.of(material("steel"), in: air, celsius: 370, wall: nil, safetyFactor: nil, stress: nil, cycled: false).flags == [.creep(from: 370)])
    }

    @Test func absAgesCreepsAndFearsTheSun() {
        // At 40 °C half of its strength is gone in 400 000 h; 20 MPa is above a third of its 40 MPa yield, 10 MPa is not.
        let outdoors = CADLife.of(
            material("ABS"), in: CADEnvironment(corrosivity: .c2, years: 5, outdoors: true), celsius: 40, wall: 2e-3, safetyFactor: 2, stress: 20e6,
            cycled: false)
        #expect(outdoors.halfLifeHours == 400_000 && outdoors.flags == [.plasticCreep(overLimit: true), .sunlight] && outdoors.loss == nil)
        let indoors = CADLife.of(material("ABS"), in: CADEnvironment(corrosivity: .c1, years: 5), celsius: 20, wall: nil, safetyFactor: nil, stress: 10e6, cycled: false)
        #expect(indoors.flags == [.plasticCreep(overLimit: false)] && indoors.halfLifeHours == 1_600_000)
        // At 80 °C half is gone in 25 000 h, within 5 years of 8766 h but not within 2.
        let hot = CADEnvironment(corrosivity: .c1, years: 5)
        #expect(CADLife.of(material("ABS"), in: hot, celsius: 80, wall: nil, safetyFactor: nil, stress: nil, cycled: false).flags.first == .heatAgeing)
        let short = CADEnvironment(corrosivity: .c1, years: 2)
        #expect(CADLife.of(material("ABS"), in: short, celsius: 80, wall: nil, safetyFactor: nil, stress: nil, cycled: false).flags == [.plasticCreep(overLimit: false)])
    }

    @Test func aCycledMetalInWetAirLosesItsEnduranceLimit() {
        let wet = CADLife.of(material("steel"), in: CADEnvironment(corrosivity: .c3, years: 20), celsius: 20, wall: nil, safetyFactor: nil, stress: nil, cycled: true)
        #expect(wet.flags == [.corrosionFatigue])
        let dry = CADLife.of(material("steel"), in: CADEnvironment(corrosivity: .c2, years: 20), celsius: 20, wall: nil, safetyFactor: nil, stress: nil, cycled: true)
        #expect(dry.flags.isEmpty)
        // A plastic has no endurance limit for corrosion to take.
        let plastic = CADLife.of(material("ABS"), in: CADEnvironment(corrosivity: .c3, years: 20), celsius: 20, wall: nil, safetyFactor: nil, stress: nil, cycled: true)
        #expect(!plastic.flags.contains(.corrosionFatigue))
    }

    @Test func aMaterialOfOnesOwnIsUnknown() {
        let own = CADMaterial(name: "bronze", youngs: 110e9, poisson: 0.34, density: 8800, yieldStrength: 200e6)
        let life = CADLife.of(own, in: CADEnvironment(corrosivity: .c5, years: 20), celsius: 500, wall: 3e-3, safetyFactor: 2, stress: 1e8, cycled: true)
        #expect(life.flags == [.unknown] && life.loss == nil && life.halfLifeHours == nil)
    }
}
