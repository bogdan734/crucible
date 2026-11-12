import CrucibleChem
import Foundation
import Testing

@testable import CrucibleRocket

/// The nozzle: the chamber's gas expanded at constant entropy, its composition re-equilibrated or frozen, against CEA and the ideal rocket.
@Suite struct RocketNozzleTests {
    private func propellant(_ name: String) throws -> RocketPropellant { try #require(RocketPropellants.named(name), "\(name)") }

    @Test func hydrogenAndOxygenExpandAsCEASays() throws {
        // RP-1311's example 8 as CEA 3.3.4 prints it, re-equilibrated all the way: the throat at 30.655 bar and 3185.673 K, c* 2332.34 m/s;
        // at an area ratio of 25, 0.205 bar and 1468.163 K, the gas leaving at 4124.410 m/s and 4348.510 m/s of impulse in vacuum. The gate
        // asks 1 % of c*; it came out within 0.01 % when this was written, and is held there.
        let chamber = try RocketChamber.burn(oxidizer: try propellant("LOX"), fuel: try propellant("LH2"), mixtureRatio: 5.55157, pressure: 53.3172e5)
        let found = try RocketNozzle.expand(chamber, areaRatio: 25, ambient: 0, flow: .shifting)
        #expect(abs(found.characteristicVelocity / 2332.34 - 1) < 1e-4, "c* \(found.characteristicVelocity)")
        #expect(abs(found.throat.pressure / 30.655e5 - 1) < 2e-4 && abs(found.throat.temperature / 3185.673 - 1) < 2e-4, "\(found.throat.pressure), \(found.throat.temperature)")
        #expect(abs(found.exit.pressure / 0.205e5 - 1) < 5e-3 && abs(found.exit.temperature / 1468.163 - 1) < 1e-3, "\(found.exit.pressure), \(found.exit.temperature)")
        #expect(abs(found.exitVelocity / 4124.410 - 1) < 1e-4 && abs(found.vacuumImpulse / 4348.510 - 1) < 1e-4, "\(found.exitVelocity), \(found.vacuumImpulse)")
    }

    @Test func tetroxideAndMMHFrozenAfterTheThroatAsCEASays() throws {
        // Example 12: N₂O₄ over MMH at 2.5 and 68.948 bar, re-equilibrated to the throat and frozen after it: c* 1707.92 m/s; at 25,
        // 0.228 bar, 1202.295 K and 3078.093 m/s of impulse in vacuum.
        let chamber = try RocketChamber.burn(oxidizer: try propellant("N2O4"), fuel: try propellant("MMH"), mixtureRatio: 2.5, pressure: 68.948e5)
        let found = try RocketNozzle.expand(chamber, areaRatio: 25, ambient: 0, flow: .frozenAfterThroat)
        #expect(abs(found.characteristicVelocity / 1707.92 - 1) < 1e-4 && abs(found.vacuumImpulse / 3078.093 - 1) < 1e-4, "\(found.characteristicVelocity), \(found.vacuumImpulse)")
        #expect(abs(found.exit.pressure / 0.228e5 - 1) < 5e-3 && abs(found.exit.temperature / 1202.295 - 1) < 1e-3, "\(found.exit.pressure), \(found.exit.temperature)")
    }

    @Test func anArgonJetExpandsAsTheIdealRocket() throws {
        // A gas of constant heat capacity and no reactions is the ideal rocket exactly: argon at 3000 K and 50 bar, γ 5/3, 39.95 g/mol.
        let argon = try #require(ChemSubstances.named("Ar"))
        let chamber = try RocketGas(species: [argon], amounts: [1 / argon.molarMass], temperature: 3000, pressure: 50e5)
        let found = try RocketNozzle.expand(chamber, areaRatio: 10, ambient: 0, flow: .frozen)
        let ratio = 50e5 / found.exit.pressure, gamma = 5.0 / 3
        #expect(abs(found.characteristicVelocity / RocketIdeal.characteristicVelocity(temperature: 3000, molarMass: argon.molarMass, gamma: gamma) - 1) < 1e-6)
        #expect(abs(RocketIdeal.areaRatio(gamma: gamma, pressureRatio: ratio) / 10 - 1) < 1e-6, "\(ratio)")
        #expect(abs(found.thrustCoefficient / RocketIdeal.thrustCoefficient(gamma: gamma, pressureRatio: ratio, ambientRatio: 0) - 1) < 1e-6)
        // Into air at 1 bar the nozzle loses the difference over its exit.
        let low = try RocketNozzle.expand(chamber, areaRatio: 10, ambient: 1e5, flow: .frozen)
        #expect(abs(low.thrustCoefficient - RocketIdeal.thrustCoefficient(gamma: gamma, pressureRatio: ratio, ambientRatio: 1e5 / 50e5)) < 1e-6)
        #expect(throws: RocketError.areaRatio(0.5)) { try RocketNozzle.expand(chamber, areaRatio: 0.5, ambient: 0, flow: .frozen) }
    }

    @Test func shiftingGivesMoreThanFrozenAndTheBandHoldsBoth() throws {
        // Re-equilibrating gives back the heat of recombination; the band runs from frozen less the most losses to shifting less the least.
        let chamber = try RocketChamber.burn(oxidizer: try propellant("LOX"), fuel: try propellant("RP-1"), mixtureRatio: 2.56, pressure: 70e5)
        let band = try RocketNozzle.band(chamber, areaRatio: 16, ambient: 1.01325e5)
        let middle = try RocketNozzle.expand(chamber, areaRatio: 16, ambient: 1.01325e5, flow: .frozenAfterThroat)
        #expect(band.frozen.impulse < middle.impulse && middle.impulse < band.shifting.impulse, "\(band.frozen.impulse) < \(middle.impulse) < \(band.shifting.impulse)")
        // Frozen from the chamber, the throat and the exit hold the chamber's moles; frozen after the throat, the exit holds the throat's.
        #expect(band.frozen.throat.amounts == chamber.amounts && band.frozen.exit.amounts == chamber.amounts && middle.exit.amounts == middle.throat.amounts)
        #expect(band.shifting.throat.amounts != chamber.amounts && middle.throat.amounts != chamber.amounts)
        #expect(abs(band.delivered.lowerBound - band.frozen.impulse * 0.94 * 0.92) < 1e-9 && abs(band.delivered.upperBound - band.shifting.impulse * 0.99 * 0.99) < 1e-9)
    }
}
