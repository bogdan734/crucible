import CrucibleChem
import Foundation
import Testing

@testable import CrucibleRocket

/// The combustion chamber: propellants burnt to equilibrium at constant enthalpy and pressure, against NASA's CEA.
@Suite struct RocketChamberTests {
    private func propellant(_ name: String) throws -> RocketPropellant { try #require(RocketPropellants.named(name), "\(name)") }

    @Test func hydrogenAndOxygenBurnAsCEASays() throws {
        // RP-1311's example 8 as CEA 3.3.4 prints it (nasa.github.io/cea, read 12.11.2026): O/F 5.55157 at 53.3172 bar burns to
        // 3383.845 K and 12.716 g/mol, frozen cp 3.934 kJ/(kg K), entropy 18.659 kJ/(kg K), mole fractions of H₂O, H₂, OH and H
        // 0.63456, 0.29479, 0.033341 and 0.033498. The gate asks 1 % of the temperature; with OH's heat of formation as CEA has it the
        // chamber is within 0.2 K and 0.005 % of the molar mass (when this was written), so it is held to 0.05 %.
        let gas = try RocketChamber.burn(oxidizer: try propellant("LOX"), fuel: try propellant("LH2"), mixtureRatio: 5.55157, pressure: 53.3172e5)
        #expect(abs(gas.temperature / 3383.845 - 1) < 5e-4 && abs(gas.molarMass / 0.012716 - 1) < 5e-4, "\(gas.temperature) K, \(gas.molarMass)")
        #expect(abs(gas.heatCapacity / 3934 - 1) < 0.002 && abs(gas.entropy / 18_659 - 1) < 5e-4, "\(gas.heatCapacity), \(gas.entropy)")
        // Frozen, cp over cv: 3.934 over 3.280 kJ/(kg K) in CEA's table.
        #expect(abs(gas.gamma - 3.934 / 3.280) < 0.002, "\(gas.gamma)")
        for (name, wanted) in [("H2O", 0.63456), ("H2", 0.29479), ("OH", 0.033341), ("H", 0.033498)] {
            #expect(abs(gas.fraction(name) / wanted - 1) < 0.01, "\(name): \(gas.fraction(name)) at \(gas.temperature) K")
        }
    }

    @Test func nitrogenTetroxideAndMMHBurnAsCEASays() throws {
        // Example 12: N₂O₄ over MMH at 2.5 and 1000 psia (68.948 bar) burns to 3382.319 K, 23.845 g/mol and 10.949 kJ/(kg K).
        let gas = try RocketChamber.burn(oxidizer: try propellant("N2O4"), fuel: try propellant("MMH"), mixtureRatio: 2.5, pressure: 68.948e5)
        #expect(abs(gas.temperature / 3382.319 - 1) < 5e-4 && abs(gas.molarMass / 0.023845 - 1) < 5e-4, "\(gas.temperature) K, \(gas.molarMass)")
        #expect(abs(gas.entropy / 10_949 - 1) < 5e-4, "\(gas.entropy)")
    }

    @Test func theChamberKeepsTheReactantsEnthalpy() throws {
        // What the gas holds at its temperature is what the propellants brought, and its atoms are theirs.
        let (oxygen, kerosene) = (try propellant("LOX"), try propellant("RP-1"))
        let gas = try RocketChamber.burn(oxidizer: oxygen, fuel: kerosene, mixtureRatio: 2.56, pressure: 70e5)
        let brought = (2.56 * oxygen.enthalpy + kerosene.enthalpy) / 3.56
        let again = try gas.frozen(at: gas.temperature, pressure: gas.pressure)
        #expect(abs(gas.enthalpy - brought) < 1e-6 * abs(brought) && abs(again.enthalpy - brought) < 1e-3 && again == gas, "\(gas.enthalpy) against \(brought)")
        let carbon = gas.moles.reduce(0.0) { sum, entry in sum + (ChemSubstances.named(entry.key)?.formula[.C, default: 0] ?? 0) * entry.value }
        #expect(abs(carbon - kerosene.atoms[.C, default: 0] / 3.56) < 1e-9 * carbon, "\(carbon)")
    }

    @Test func aRicherMixtureIsColderAndLighter() throws {
        // Hydrogen past what the oxygen burns stays as light, cool gas: at O/F 4 the chamber is colder and its gas lighter than at 6.
        let (oxygen, hydrogen) = (try propellant("LOX"), try propellant("LH2"))
        let rich = try RocketChamber.burn(oxidizer: oxygen, fuel: hydrogen, mixtureRatio: 4, pressure: 50e5)
        let lean = try RocketChamber.burn(oxidizer: oxygen, fuel: hydrogen, mixtureRatio: 6, pressure: 50e5)
        #expect(rich.temperature < lean.temperature - 200 && rich.molarMass < lean.molarMass, "\(rich.temperature), \(lean.temperature)")
    }
}
