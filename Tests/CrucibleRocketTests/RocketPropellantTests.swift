import CrucibleChem
import Foundation
import Testing

@testable import CrucibleRocket

/// Propellants as they are loaded: what a kilogram is made of and the enthalpy it brings, from NASA's own data.
@Suite struct RocketPropellantTests {
    private func propellant(_ name: String) throws -> RocketPropellant { try #require(RocketPropellants.named(name), "\(name)") }

    /// J/kg of `oxidizer` and `fuel` mixed at `ratio`, oxidizer over fuel by mass.
    private func mixed(_ oxidizer: RocketPropellant, _ fuel: RocketPropellant, _ ratio: Double) -> Double {
        (ratio * oxidizer.enthalpy + fuel.enthalpy) / (1 + ratio)
    }

    @Test func theAssignedEnthalpiesAreNASAs() throws {
        // thermo.inp of NASA's CEA (read 12.11.2026): liquid oxygen −12 979 J/mol of 31.9988 g/mol at 90.17 K, liquid hydrogen −9012 J/mol
        // of 2.01588 g/mol at 20.27 K.
        let (oxygen, hydrogen) = (try propellant("LOX"), try propellant("LH2"))
        #expect(abs(oxygen.enthalpy + 12_979 / 0.0319988) < 1e-6 && oxygen.temperature == 90.17 && hydrogen.temperature == 20.27, "\(oxygen)")
        #expect(abs(oxygen.atoms[.O, default: 0] - 2 / 0.0319988) < 1e-9 && oxygen.atoms.count == 1)
        // Mixed at O/F 5.55157 they hold −1026.05 kJ/kg, the chamber enthalpy CEA 3.3.4 prints for RP-1311's example 8; N₂O₄ and MMH at
        // 2.5 hold +199.89 kJ/kg, its example 12 (nasa.github.io/cea, read 12.11.2026).
        let eight = mixed(oxygen, hydrogen, 5.55157), twelve = mixed(try propellant("N2O4"), try propellant("MMH"), 2.5)
        #expect(abs(eight / 1000 + 1026.05) < 0.01 && abs(twelve / 1000 - 199.89) < 0.01, "\(eight), \(twelve)")
    }

    @Test func peroxideOfAStrengthIsItsBlendWithWater() throws {
        // 90 % by mass: nine parts of H₂O₂(L) and one of water in every element and in the enthalpy; the volumes added, 1387 kg/m³.
        let peroxide = try RocketPropellants.peroxide(strength: 0.9)
        let (pure, water) = (try propellant("H2O2(L)"), try propellant("H2O(L)"))
        #expect(abs(peroxide.enthalpy - (0.9 * pure.enthalpy + 0.1 * water.enthalpy)) < 1e-6 * abs(pure.enthalpy))
        #expect(abs(peroxide.atoms[.H, default: 0] - (0.9 * pure.atoms[.H, default: 0] + 0.1 * water.atoms[.H, default: 0])) < 1e-9)
        #expect(abs(peroxide.density - 1 / (0.9 / pure.density + 0.1 / water.density)) < 1e-9 && peroxide.name == "H2O2 90 %", "\(peroxide)")
        #expect(throws: RocketError.strength(1.2)) { try RocketPropellants.peroxide(strength: 1.2) }
    }

    @Test func everyPropellantNamesItsSourceAndIsFoundByItsNames() throws {
        #expect(RocketPropellants.all.count == 11 && RocketPropellants.all.allSatisfy { !$0.source.isEmpty && $0.density > 0 && !$0.atoms.isEmpty })
        let (kerosene, perchlorate) = (try propellant("керосин"), try propellant("perchlorate"))
        #expect(kerosene.name == "RP-1" && perchlorate.name == "NH4ClO4" && RocketPropellants.named("unobtainium") == nil)
        // RP-1 is NASA's CH₁.₉₅ of 13.976 g/mol; perchlorate brings the chlorine its products need.
        #expect(abs(kerosene.atoms[.H, default: 0] / kerosene.atoms[.C, default: 0] - 1.95) < 1e-12 && perchlorate.atoms[.Cl] != nil)
    }
}
