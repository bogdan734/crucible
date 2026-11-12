import CrucibleChem
import Foundation
import Testing

@testable import CrucibleEngine

/// Metghalchi and Keck's laminar burning velocity and the burn duration it stretches or shortens (`docs/research/2026-11-12-fuels-note.md`
/// §2): the hand numbers of the fits.
@Suite struct EngineFlameTests {
    private func fuel(_ name: String) -> ChemFuel {
        guard let found = ChemFuels.named(name) else { preconditionFailure("no fuel \(name)") }
        return found
    }

    private func pure(_ name: String) -> ChemFuel {
        guard let substance = ChemSubstances.named(name) else { preconditionFailure("no substance \(name)") }
        return ChemFuel(name: name, mixture: ChemMixture([(substance, 1)], basis: .mass), state: .gas, source: "test")
    }

    @Test func theFitsGiveTheirSpeedsAtStoichiometry() throws {
        // B_m + B_φ (1 − φ_m)², cm/s: petrol 30.5 − 54.9 · 0.21² = 28.08; propane-butane 34.2 − 138.7 · 0.08² = 33.31; methanol
        // 36.9 − 140.5 · 0.11² = 35.20; methane 35.0 − 138.7 · 0.06² = 34.50.
        for (name, speed) in [("95", 28.079), ("LPG", 33.312), ("methanol", 35.200)] {
            let found = try #require(try EngineFlame.laminarSpeed(fuel(name), phi: 1))
            #expect(abs(found * 100 - speed) < 0.001, "\(name): \(found * 100) cm/s")
        }
        #expect(abs((try EngineFlame.laminarSpeed(pure("methane"), phi: 1) ?? 0) * 100 - 34.501) < 0.001)
        // Natural gas is blended by mass over what burns in it: methane 90.2 %, ethane and propane 9.8 % on propane's fit, the nitrogen left out.
        #expect(abs((try EngineFlame.laminarSpeed(fuel("CNG"), phi: 1) ?? 0) * 100 - 34.38) < 0.01)
        #expect(try EngineFlame.laminarSpeed(fuel("diesel"), phi: 1) == nil)
    }

    @Test func aLeanMixtureBurnsLonger() throws {
        // At λ 1.2 petrol burns at 30.5 − 54.9 (0.833 − 1.21)² = 22.70 cm/s: 40° stretch by (28.08 / 22.70)^(2/3) to 46.1°.
        let lean = try #require(try EngineFlame.duration(40, fuel: fuel("95"), phi: 1 / 1.2))
        #expect(abs(lean - 46.08) < 0.01, "\(lean)")
        #expect(abs((try EngineFlame.duration(40, fuel: fuel("95"), phi: 1) ?? 0) - 40) < 1e-9)
        // At λ 4 the fit gives petrol no speed at all: it does not burn.
        #expect(throws: EngineError.noFlame("95", lambda: 4)) { try EngineFlame.duration(40, fuel: fuel("95"), phi: 0.25) }
    }

    @Test func hydrogenBurnsInAFractionOfTheAngle() throws {
        // 2.1 m/s against petrol's 0.2808: 40° shrink by (0.2808 / 2.1)^(2/3) to 10.46°.
        let fast = try #require(try EngineFlame.duration(40, fuel: fuel("hydrogen"), phi: 1))
        #expect(fast < 40.0 / 3 && abs(fast - 10.46) < 0.01, "\(fast)")
        #expect(try EngineFlame.duration(40, fuel: fuel("diesel"), phi: 1) == nil)
    }
}
