import Foundation
import Testing

@testable import CrucibleChem

/// What a fuel's composition gives without an engine: the air it needs, the CO2 it makes, the heat it holds; the hand numbers of
/// `docs/research/2026-11-12-fuels-note.md` §1 and the U.S. DOE table of fuel properties.
@Suite struct ChemFuelTests {
    private func substance(_ name: String) throws -> ChemSubstance { try #require(ChemSubstances.named(name), "\(name)") }

    private func pure(_ name: String, _ state: ChemFuel.State) throws -> ChemFuel {
        ChemFuel(name: name, mixture: ChemMixture([(try substance(name), 1)], basis: .mass), state: state, source: "test")
    }

    /// A fuel known only by its atoms per carbon, as the note writes petrol and diesel.
    private func perCarbon(hydrogen: Double) -> ChemFuel {
        let lump = ChemSubstance(name: "CH\(hydrogen)", aliases: [], formula: [.C: 1, .H: hydrogen], gas: nil, liquid: nil, source: "test")
        return ChemFuel(name: lump.name, mixture: ChemMixture([(lump, 1)], basis: .mass), state: .liquid, source: "test")
    }

    @Test func theAirAFuelNeedsFollowsFromItsAtoms() throws {
        let cases: [(ChemFuel, Double)] = [
            (try pure("methane", .gas), 17.23), (try pure("propane", .gas), 15.67), (try pure("ethanol", .liquid), 9.00),
            (try pure("methanol", .liquid), 6.47), (try pure("hydrogen", .gas), 34.29), (perCarbon(hydrogen: 1.87), 14.60), (perCarbon(hydrogen: 1.8), 14.50),
        ]
        for (fuel, wanted) in cases {
            let found = try fuel.stoichiometricAirFuel()
            #expect(abs(found - wanted) / wanted < 0.005, "\(fuel.name): \(found)")
        }
    }

    @Test func theCarbonDioxideIsTheCarbonBurnt() throws {
        let cases: [(ChemFuel, Double)] = [
            (perCarbon(hydrogen: 1.87), 3.17), (perCarbon(hydrogen: 1.8), 3.18), (try pure("methane", .gas), 2.74), (try pure("propane", .gas), 2.99),
            (try pure("ethanol", .liquid), 1.91),
        ]
        for (fuel, wanted) in cases {
            let found = try fuel.carbonDioxidePerKilogram()
            #expect(abs(found - wanted) / wanted < 0.005, "\(fuel.name): \(found)")
        }
        #expect(try pure("hydrogen", .gas).carbonDioxidePerKilogram() == 0)
    }

    @Test func theHeatItHoldsIsTheHeatOfFormationOfWhatItBurnsTo() throws {
        // Lower heating values as the note gives them (Heywood, Table D.4; the U.S. DOE table agrees within 1 %): MJ/kg, liquids as liquids.
        let cases: [(ChemFuel, Double)] = [
            (try pure("methane", .gas), 50.0), (try pure("propane", .gas), 46.4), (try pure("ethanol", .liquid), 26.9),
            (try pure("methanol", .liquid), 19.9), (try pure("hydrogen", .gas), 120.0),
        ]
        for (fuel, wanted) in cases {
            let found = try fuel.lowerHeatingValue() / 1e6
            #expect(abs(found - wanted) / wanted < 0.01, "\(fuel.name): \(found)")
        }
        // A kilogram of mixture holds nearly the same on any hydrocarbon; hydrogen more (note §1).
        #expect(abs(try pure("methane", .gas).energyPerStoichiometricMixture() / 1e6 - 2.74) < 0.03)
        #expect(abs(try pure("hydrogen", .gas).energyPerStoichiometricMixture() / 1e6 - 3.40) < 0.03)
        // Evaporating takes heat: the gas holds more than the liquid by its heat of evaporation.
        let liquid = try pure("ethanol", .liquid), vapour = try pure("ethanol", .gas)
        let evaporation = try #require(try substance("ethanol").liquid).evaporationHeat
        #expect(abs((try vapour.lowerHeatingValue() - (try liquid.lowerHeatingValue())) - evaporation) < 1)
    }

    @Test func aBlendIsTheSumOfItsPartsByMass() throws {
        let e10 = try #require(ChemFuels.named("E10")), petrol = try #require(ChemFuels.named("95")), ethanol = try pure("ethanol", .liquid)
        // A tenth of ethanol by volume is a little more than a tenth by mass: 789 against about 743 kg/m3.
        let share = 0.1 * 789 / (0.1 * 789 + 0.9 * (try petrol.density()))
        let fractions = try e10.mixture.massFractions()
        #expect(abs(try #require(fractions.last) - share) < 1e-3, "\(fractions)")
        let properties: [(ChemFuel) -> () throws -> Double] = [ChemFuel.stoichiometricAirFuel, ChemFuel.lowerHeatingValue, ChemFuel.carbonDioxidePerKilogram]
        for property in properties {
            let blended = try property(e10)(), parts = (1 - share) * (try property(petrol)()) + share * (try property(ethanol)())
            #expect(abs(blended - parts) / parts < 2e-3, "\(blended) against \(parts)")
        }
        #expect(abs(try e10.lowerHeatingValue() / (try petrol.lowerHeatingValue()) - 0.96) < 0.01, "about 4 % less energy per kg")
    }

    @Test func thePresetsCarryTheirRatingsAndSources() throws {
        #expect(ChemFuels.all.count == 13 && ChemFuels.all.allSatisfy { !$0.source.isEmpty })
        let petrol = try #require(ChemFuels.named("95"))
        #expect(petrol.ratings.ron == 95 && petrol.ratings.mon == 85 && ChemFuels.named("бензин 92")?.ratings.ron == 92)
        #expect(ChemFuels.named("e85")?.name == "E85" && ChemFuels.named("Пропан-Бутан")?.name == "LPG" && ChemFuels.named("kerosene") == nil)
        #expect(ChemFuels.named("diesel")?.ratings.cetane == 51 && ChemFuels.named("hydrogen")?.ratings == ChemFuel.Ratings())
        // Petrol stands in by a toluene reference fuel: its atoms and heat are those of petrol within a few percent.
        let air = try petrol.stoichiometricAirFuel(), heat = try petrol.lowerHeatingValue() / 1e6
        #expect(abs(air - 14.6) / 14.6 < 0.01 && abs(heat - 43.4) / 43.4 < 0.02, "\(air), \(heat) MJ/kg")
        #expect(abs(try petrol.density() - 743) < 5, "EN 228 allows 720 to 775 kg/m3")
    }

    @Test func aMixtureThatCannotBeWeighedIsRefused() throws {
        let methane = try substance("methane"), ethanol = try substance("ethanol")
        #expect(throws: ChemError.mixedStates) { try ChemMixture([(methane, 0.5), (ethanol, 0.5)], basis: .volume).massFractions() }
        #expect(throws: ChemError.badShares) { try ChemMixture([(methane, 0), (ethanol, 0)], basis: .mass).massFractions() }
        #expect(throws: ChemError.badShares) { try ChemMixture([(methane, -1), (ethanol, 2)], basis: .mass).massFractions() }
        #expect(throws: ChemError.noLiquid("CH4")) { try pure("methane", .liquid).lowerHeatingValue() }
        #expect(throws: ChemError.noLiquid("CH4")) { try ChemFuels.named("CNG")?.density() }
        // A gas by volume is a gas by mole: natural gas weighs its molecules.
        let gas = try ChemMixture([(methane, 0.5), (try substance("ethane"), 0.5)], basis: .volume).massFractions()
        #expect(abs(gas[0] - 16.043 / (16.043 + 30.069)) < 1e-4, "\(gas)")
        #expect(try ChemMixture([(methane, 0.5), (try substance("ethane"), 0.5)], basis: .mole).massFractions() == gas)
    }

    @Test func aFuelsHeatingValueIsOffByItsPartsEstimates() throws {
        // The table's substances are measured: no spread. Isobutanol as estimated, burnt as a liquid: the spreads of its heat of
        // formation and of its heat of evaporation, as independent ones, over its molar mass; as a gas the first alone; with its heating
        // value typed, none. Half of it by mass in isooctane halves the spread.
        let table = try #require(ChemFuels.named("95"))
        #expect(try table.lowerHeatingValueSpread() == 0 && table.estimatedParts.isEmpty)
        let found = try ChemEstimates(try ChemStructure(smiles: "CC(C)CO")), butanol = found.substance(name: "isobutanol")
        func fuel(_ parts: [(ChemSubstance, Double)], _ state: ChemFuel.State) -> ChemFuel { ChemFuel(name: "own", mixture: ChemMixture(parts, basis: .mass), state: state, source: "test") }
        let formation = try #require(found.values[.formationEnthalpy]).spread, evaporation = try #require(found.values[.evaporationHeat]).spread
        #expect(formation == 10e3 && evaporation > 3e3)
        #expect(try abs(fuel([(butanol, 1)], .liquid).lowerHeatingValueSpread() - (formation * formation + evaporation * evaporation).squareRoot() / butanol.molarMass) < 1e-6)
        #expect(try abs(fuel([(butanol, 1)], .gas).lowerHeatingValueSpread() - formation / butanol.molarMass) < 1e-6)
        let isooctane = try #require(ChemSubstances.named("C8H18"))
        #expect(try abs(fuel([(butanol, 1), (isooctane, 1)], .liquid).lowerHeatingValueSpread() / fuel([(butanol, 1)], .liquid).lowerHeatingValueSpread() - 0.5) < 1e-12)
        let typed = try ChemEstimates(try ChemStructure(smiles: "CC(C)CO"), typed: .init(lowerHeatingValue: 33.0e6)).substance(name: "isobutanol")
        #expect(try fuel([(typed, 1)], .liquid).lowerHeatingValueSpread() == 0 && abs(fuel([(typed, 1)], .gas).lowerHeatingValueSpread() - evaporation / butanol.molarMass) < 1e-6)
        #expect(fuel([(typed, 1), (isooctane, 1)], .liquid).estimatedParts.map(\.name) == ["isobutanol"])
    }
}
