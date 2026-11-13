import Foundation
import Testing

@testable import CrucibleChem

/// A structure's estimated properties: the port against the prototype's file, the estimates against the table's own substances and
/// against measurement, and what a typed value does.
@Suite struct ChemEstimatesTests {
    private func estimates(_ smiles: String, typed: ChemEstimates.Typed = .init()) throws -> ChemEstimates {
        try ChemEstimates(try ChemStructure(smiles: smiles), typed: typed)
    }

    private func close(_ ours: Double, _ theirs: Double, _ tolerance: Double = 1e-9) -> Bool { abs(ours - theirs) <= tolerance * max(abs(theirs), 1e-300) }

    /// The table's own substance by its name, and its structure.
    private static let tabled: [(name: String, smiles: String)] = [
        ("CH3OH", "CO"), ("C2H5OH", "CCO"), ("C7H8", "Cc1ccccc1"), ("C7H16", "CCCCCCC"), ("C8H18", "CC(C)CC(C)(C)C"), ("C3H8", "CCC"), ("C4H10", "CCCC"), ("C2H6", "CC"),
        ("C2H4", "C=C"),
    ]

    @Test func thePortGivesThePrototypesNumbers() throws {
        // Every structure the prototype estimated has here its numbers and spreads to 1e-9 of each, no property more and none fewer, and
        // the same fit of the gas; those it refused at this step are refused in its words.
        var compared = 0
        for (smiles, expected) in try ChemStructureTests.reference() where expected["stage"] == nil || expected["stage"] as? String == "estimate" {
            let structure = try ChemStructure(smiles: smiles)
            if let reason = expected["refused"] as? String {
                #expect(throws: ChemStructure.Problem(reason), "\(smiles)") { try ChemEstimates(structure) }
                continue
            }
            let found = try ChemEstimates(structure)
            #expect(try close(found.molarMass, #require(expected["molarMass"] as? Double)), "\(smiles)")
            for property in ChemProperty.allCases {
                guard let pair = expected[property.rawValue] as? [Any], let value = pair[0] as? Double, let spread = pair[1] as? Double else {
                    #expect(found.values[property] == nil, "\(smiles) \(property)")
                    continue
                }
                let ours = try #require(found.values[property], "\(smiles) \(property)")
                #expect(close(ours.value, value) && close(ours.spread, spread) && !ours.typed, "\(smiles) \(property): \(ours.value) ± \(ours.spread) against \(value) ± \(spread)")
                compared += 1
            }
            let gas = found.substance(name: smiles).gas
            guard let fit = expected["gasFit"] as? [String: Any], let rows = fit["coefficients"] as? [[Double]] else {
                #expect(gas == nil, "\(smiles)")
                continue
            }
            let ours = try #require(gas, "\(smiles)")
            #expect(ours.ranges == fit["ranges"] as? [Double] && ours.coefficients.count == 2)
            for (row, theirs) in zip(ours.coefficients, rows) {
                #expect(row.count == 7 && zip(row, theirs).allSatisfy { abs($0 - $1) <= 1e-9 * max(abs($1), 1e-12) }, "\(smiles): \(row) against \(theirs)")
            }
        }
        #expect(compared > 800)
    }

    @Test func acetoneIsTheWorkedExample() throws {
        // Wikipedia's example takes the boiling point as summed, 322.11 K: critical point 500.5590 K, 48.0250 bar and 209.5 cm³/mol, heat
        // of formation −217.83 kJ/mol, and 75.3264 J/(mol·K) at 300 K. Left to itself the boiling point is Stein and Brown's, 326.97 K.
        let acetone = try estimates("CC(C)=O", typed: .init(boiling: 322.11))
        func value(_ property: ChemProperty) throws -> Double { try #require(acetone.values[property]).value }
        #expect(try abs(value(.criticalTemperature) - 500.5590) < 5e-5 && abs(value(.criticalPressure) / 1e5 - 48.0250) < 5e-5)
        #expect(try abs(value(.criticalVolume) * 1e6 - 209.5) < 1e-9 && abs(value(.formationEnthalpy) / 1e3 + 217.83) < 1e-9)
        #expect(try abs(#require(acetone.substance(name: "acetone").gas).heatCapacity(300) - 75.3264) < 5e-5)
        #expect(try abs(#require(estimates("CC(C)=O").values[.boiling]).value - 326.9676) < 1e-4)
        // Past 700 K as summed, Stein and Brown's other line: tetracosane's 748.72 K becomes 641.41 K (the first line would give 639.51).
        #expect(try abs(#require(estimates(String(repeating: "C", count: 24)).values[.boiling]).value - 641.4118) < 1e-3)
    }

    @Test func heatsOfFormationStandAgainstTheTablesOwn() throws {
        // Against NASA's fits of the table: heptane, isooctane, toluene, ethanol, propane and butane within 3 kJ/mol; methanol, of the wide
        // class, 15 away and inside its 35.
        for (name, smiles) in Self.tabled where !["CH3OH", "C2H6", "C2H4"].contains(name) {
            let table = try #require(ChemSubstances.named(name)?.gas).enthalpy(298.15)
            let ours = try #require(estimates(smiles).values[.formationEnthalpy])
            #expect(abs(ours.value - table) < 3e3, "\(name): \(ours.value) against \(table)")
        }
        let methanol = try #require(estimates("CO").values[.formationEnthalpy]), table = try #require(ChemSubstances.named("CH3OH")?.gas).enthalpy(298.15)
        #expect(methanol.spread == 35e3 && abs(methanol.value - table) > 10e3 && abs(methanol.value - table) < methanol.spread)
        #expect(try #require(estimates("CCCCCCC").values[.formationEnthalpy]).spread == 10e3)
    }

    @Test func theGasFitStandsAgainstNASAsToTheCylindersHeat() throws {
        // The engine asks the fresh charge for its energy up to 3500 K. Against NASA's fits of nine of the table's substances the heat
        // capacity stays within 6 % from 300 to 1200 K and within 9 % on to 3500 K, and the enthalpy from 298 to 3000 K within 7 %; at the
        // knee, 1200 K, heat capacity, enthalpy and entropy pass from one range to the other without a step.
        for (name, smiles) in Self.tabled {
            let table = try #require(ChemSubstances.named(name)?.gas), ours = try #require(estimates(smiles).substance(name: name).gas)
            for temperature in stride(from: 300.0, through: 3500, by: 100) {
                let ratio = try ours.heatCapacity(temperature) / table.heatCapacity(temperature)
                #expect(abs(ratio - 1) < (temperature <= 1200 ? 0.06 : 0.09), "\(name) at \(temperature) K: \(ratio)")
            }
            let rise = try (ours.enthalpy(3000) - ours.enthalpy(298.15)) / (table.enthalpy(3000) - table.enthalpy(298.15))
            #expect(abs(rise - 1) < 0.07, "\(name): \(rise)")
            let (below, above) = (ChemEstimates.knee - 1e-6, ChemEstimates.knee + 1e-6)
            #expect(try abs(ours.heatCapacity(above) / ours.heatCapacity(below) - 1) < 1e-8 && abs(ours.enthalpy(above) - ours.enthalpy(below)) < 1e-3)
            #expect(try abs(ours.entropy(above) - ours.entropy(below)) < 1e-6 && ours.ranges == [200, 1200, 6000])
        }
    }

    @Test func theEstimatesMissMeasurementAsTheNoteSays() throws {
        // On the 37 compounds of the reference set (NIST, Wikipedia) the rms misses stay within a tenth above what the note measured: a
        // recipe that worsens one shows here.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/chem_reference_set.json")
        let file = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let compounds = try #require(file["compounds"] as? [[String: Any]])
        var misses: [String: [Double]] = [:]
        func record(_ key: String, _ estimate: Double?, _ measured: Double?, relative: Bool = true) {
            guard let estimate, let measured else { return }
            misses[key, default: []].append(relative ? (estimate / measured - 1) * 100 : estimate - measured)
        }
        for compound in compounds {
            let smiles = try #require(compound["smiles"] as? String)
            let found = try estimates(smiles), gas = found.substance(name: smiles).gas
            func measured(_ key: String) -> Double? { compound[key] as? Double }
            record("boiling", found.values[.boiling]?.value, measured("boilingK"), relative: false)
            if let formation = found.values[.formationEnthalpy] {
                record(formation.spread > 20e3 ? "formation, wide" : "formation", formation.value / 1e3, measured("formationGasKJ"), relative: false)
            }
            record("evaporation", found.values[.evaporationHeat].map { $0.value / 1e3 }, measured("evaporationKJ"))
            if let at = measured("densityK"), abs(at - 293.15) < 6 { record("density", found.values[.density]?.value, measured("density")) }
            let donor = !ChemEstimates.donors.isDisjoint(with: found.groups.counts.keys)
            record(donor ? "liquid heat, donors" : "liquid heat", found.values[.heatCapacityLiquid]?.value, measured("liquidHeatCapacity"))
            if let at = measured("viscosityK"), abs(at - 298.15) < 0.1 {
                record("viscosity", found.values[.viscosity].map { $0.value * 1e3 }, measured("viscosityMilliPascalSecond"))
            }
            for (temperature, value) in compound["gasHeatCapacity"] as? [String: Double] ?? [:] {
                record("gas heat at \(temperature)", try gas?.heatCapacity(try #require(Double(temperature))), value)
            }
        }
        let limits: [String: (count: Int, rms: Double)] = [
            "boiling": (37, 15.18), "formation": (22, 5.33), "formation, wide": (13, 22.67), "evaporation": (34, 7.32), "density": (32, 4.62), "liquid heat": (26, 4.60),
            "liquid heat, donors": (7, 10.71), "viscosity": (14, 15.89), "gas heat at 300": (26, 2.68), "gas heat at 600": (26, 1.68), "gas heat at 1000": (26, 1.77),
            "gas heat at 1500": (24, 3.25), "gas heat at 2000": (7, 2.02), "gas heat at 3000": (7, 4.22),
        ]
        #expect(Set(misses.keys) == Set(limits.keys))
        for (key, limit) in limits {
            let values = misses[key] ?? [], rms = (values.reduce(0) { $0 + $1 * $1 } / Double(max(values.count, 1))).squareRoot()
            #expect(values.count == limit.count && rms < limit.rms * 1.1 && rms > limit.rms * 0.9, "\(key): \(values.count) compounds, rms \(rms)")
        }
    }

    @Test func aHeatCapacityOverItsLimitStaysLevel() {
        // Above the knee the heat capacity is led to its classical limit, 3N − 2 over R, reached at the top; a cubic already over the
        // limit at the knee is not led down to it.
        let rising = ChemEstimates.heatCapacityFit(cubic: [2 * NASA7.gasConstant, 0, 0, 0], atoms: 2)
        #expect(abs(ChemEstimates.polynomial(rising.high, ChemEstimates.knee) - 2) < 1e-9 && abs(ChemEstimates.polynomial(rising.high, ChemEstimates.top) - 4) < 1e-9)
        #expect(ChemEstimates.polynomial(rising.high, 3000) > 2 && ChemEstimates.polynomial(rising.high, 3000) < 4)
        let over = ChemEstimates.heatCapacityFit(cubic: [100 * NASA7.gasConstant, 0, 0, 0], atoms: 2)
        for temperature in [ChemEstimates.knee, 3000, ChemEstimates.top] { #expect(abs(ChemEstimates.polynomial(over.high, temperature) - 100) < 1e-9) }
    }

    @Test func aTypedValueReplacesItsEstimateAndReanchorsWhatHangsOnIt() throws {
        // Ethanol's measured boiling point, 351.5 K, is kept as typed; the critical temperature follows it (within 13 K now, not 30) and the
        // density, heat of evaporation and conductivity move with it.
        let (left, typed) = (try estimates("CCO"), try estimates("CCO", typed: .init(boiling: 351.5)))
        #expect(typed.values[.boiling] == .typed(351.5) && left.values[.boiling]?.spread == 15 && left.values[.boiling]?.typed == false)
        let (free, anchored) = (try #require(left.values[.criticalTemperature]), try #require(typed.values[.criticalTemperature]))
        #expect(try close(anchored.value / free.value, 351.5 / (#require(left.values[.boiling]).value)) && free.spread == 30 && anchored.spread == 13)
        for property in [ChemProperty.density, .evaporationHeat, .conductivity, .heatCapacityLiquid] {
            #expect(typed.values[property]?.value != left.values[property]?.value, "\(property)")
        }
        // Typed properties of the liquid stand as typed, per mole where the estimate is; the others are estimated as before.
        let molar = left.molarMass
        let measured = try estimates("CCO", typed: .init(density: 789.45, evaporationHeat: 918e3, heatCapacityLiquid: 2440, viscosity: 1.074e-3, conductivity: 0.167, freezing: 159))
        #expect(measured.values[.density] == .typed(789.45) && measured.values[.evaporationHeat] == .typed(918e3 * molar) && measured.values[.heatCapacityLiquid] == .typed(2440 * molar))
        #expect(measured.values[.viscosity] == .typed(1.074e-3) && measured.values[.conductivity] == .typed(0.167) && measured.values[.boiling] == left.values[.boiling])
        let liquid = try #require(measured.substance(name: "ethanol").liquid)
        #expect(liquid.density == 789.45 && close(liquid.evaporationHeat, 918e3) && close(liquid.heatCapacity, 2440) && liquid.viscosity == 1.074e-3 && liquid.freezing == 159)
        #expect(try #require(left.substance(name: "ethanol").liquid).freezing == nil)
        // A typed heat of formation of the gas stands as typed.
        #expect(try estimates("CCO", typed: .init(formationEnthalpy: -234e3)).values[.formationEnthalpy] == .typed(-234e3))
    }

    @Test func aTypedHeatingValueComesBackThroughTheFuel() throws {
        // Isobutanol typed at 33.0 MJ/kg: the liquid's heat of formation is fixed by it, the gas's lies the estimated heat of evaporation
        // above with that estimate's spread, and the fuel made of it gives 33.0 MJ/kg back to 1e-9.
        let found = try estimates("CC(C)CO", typed: .init(lowerHeatingValue: 33.0e6))
        let (liquid, gas, evaporation) = (try #require(found.values[.formationEnthalpyLiquid]), try #require(found.values[.formationEnthalpy]), try #require(found.values[.evaporationHeat]))
        #expect(liquid.typed && liquid.spread == 0 && close(gas.value, liquid.value + evaporation.value) && gas.spread == evaporation.spread && !gas.typed)
        let fuel = ChemFuel(name: "isobutanol", mixture: ChemMixture([(found.substance(name: "isobutanol"), 1)], basis: .mass), state: .liquid, source: "test")
        #expect(try close(fuel.lowerHeatingValue(), 33.0e6))
        // Dimethyl ether is a gas at room temperature: its typed heating value is the gas's.
        let ether = try estimates("COC", typed: .init(lowerHeatingValue: 28.9e6))
        #expect(ether.values[.formationEnthalpy]?.typed == true && ether.values[.formationEnthalpyLiquid] == nil)
        let gasFuel = ChemFuel(name: "DME", mixture: ChemMixture([(ether.substance(name: "DME"), 1)], basis: .mass), state: .gas, source: "test")
        #expect(try close(gasFuel.lowerHeatingValue(), 28.9e6))
        // Without a typed value none of this is there, and both typed at once are refused.
        #expect(try estimates("CC(C)CO").values[.formationEnthalpyLiquid] == nil)
        #expect(throws: ChemStructure.Problem("give the heat of formation or the heating value, not both: each fixes the other")) {
            try estimates("CCO", typed: .init(formationEnthalpy: -234e3, lowerHeatingValue: 26.8e6))
        }
    }

    @Test func whatTheGroupsDoNotCoverIsWithheldUntilTyped() throws {
        // Methylhydrazine's N–N bond is outside the groups: no heat of formation, no entropy, no gas to burn; its liquid is estimated all
        // the same. With the heat of formation typed the gas is there, without an entropy: its fit refuses to give one.
        let hydrazine = try estimates("CNN")
        #expect(hydrazine.values[.formationEnthalpy] == nil && hydrazine.values[.entropy] == nil && hydrazine.values[.density] != nil)
        let untyped = hydrazine.substance(name: "MMH")
        #expect(untyped.gas == nil && untyped.liquid != nil)
        let gas = try #require(try estimates("CNN", typed: .init(formationEnthalpy: 94.6e3)).substance(name: "MMH").gas)
        #expect(try close(gas.enthalpy(298.15), 94.6e3) && gas.coefficients.allSatisfy { $0.count == 6 })
        #expect(throws: ChemError.noEntropy) { try gas.entropy(298.15) }
        #expect(throws: ChemError.noEntropy) { try gas.gibbs(298.15) }
        // Ethanol's fit has its entropy: 284.8 J/(mol·K) at 298.15 K, as the note has it.
        #expect(try abs(#require(estimates("CCO").substance(name: "ethanol").gas).entropy(298.15) - 284.798) < 1e-3)
    }

    @Test func gasesHaveNoLiquidAndPolyolsNoViscosity() throws {
        // Propane and dimethyl ether boil under 298.15 K: no liquid block. Glycol, glycerol and a diacid have two hydroxyls or more: no
        // viscosity; one hydroxyl keeps it. Aniline's amine has no viscosity in the table.
        for smiles in ["CCC", "COC"] {
            let gas = try estimates(smiles)
            #expect([ChemProperty.density, .evaporationHeat, .heatCapacityLiquid, .viscosity, .conductivity].allSatisfy { gas.values[$0] == nil }, "\(smiles)")
            #expect(gas.substance(name: smiles).liquid == nil && gas.substance(name: smiles).gas != nil)
        }
        for smiles in ["OCCO", "OCC(O)CO", "OC(=O)CCC(=O)O", "OCCC(=O)O"] { #expect(try estimates(smiles).values[.viscosity] == nil, "\(smiles)") }
        #expect(try estimates("CCO").values[.viscosity] != nil && estimates("CCC(=O)O").values[.viscosity] != nil && estimates("Nc1ccccc1").values[.viscosity] == nil)
        #expect(try estimates("OCCO", typed: .init(viscosity: 16.1e-3)).values[.viscosity] == .typed(16.1e-3))
    }

    @Test func theSpreadsFollowTheClassOfTheMolecule() throws {
        // Density within 5 %, 15 % past twelve atoms; liquid heat capacity within 5 %, 15 % with a nitro or nitrile group, and for a
        // hydrogen-bond donor half the gap between the two rules but a tenth at least.
        func share(_ smiles: String, _ property: ChemProperty) throws -> Double {
            let estimate = try #require(estimates(smiles).values[property], "\(smiles)")
            return estimate.spread / estimate.value
        }
        #expect(try close(share("CCCCCCCCCCCC", .density), 0.05) && close(share("CCCCCCCCCCCCC", .density), 0.15))
        #expect(try close(share("CCCCCCC", .heatCapacityLiquid), 0.05) && close(share("CC#N", .heatCapacityLiquid), 0.15) && close(share("C[N+](=O)[O-]", .heatCapacityLiquid), 0.15))
        #expect(try share("CCO", .heatCapacityLiquid) > 0.2 && share("CC(O)CC", .heatCapacityLiquid) > 0.15 && close(share("Nc1ccccc1", .heatCapacityLiquid), 0.10))
        #expect(try close(share("CCO", .evaporationHeat), 0.08) && close(share("CCO", .viscosity), 0.25) && close(share("CCO", .conductivity), 0.15))
        #expect(try close(share("CCO", .criticalPressure), 0.06) && close(share("CCO", .criticalVolume), 0.03) && close(share("CCO", .heatCapacityGas), 0.03))
    }

    @Test func theSubstanceStandsBesideTheTables() throws {
        // Ethanol as estimated: its atoms, its gas and liquid in the table's units, and every number's estimate kept with it.
        let found = try estimates("CCO"), ethanol = found.substance(name: "my ethanol", aliases: ["мой спирт"])
        #expect(ethanol.name == "my ethanol" && ethanol.aliases == ["мой спирт"] && ethanol.formula == [.C: 2, .H: 6, .O: 1] && ethanol.estimated == found.values)
        let liquid = try #require(ethanol.liquid), molar = ethanol.molarMass
        #expect(try close(liquid.density, #require(found.values[.density]).value) && close(liquid.evaporationHeat * molar, #require(found.values[.evaporationHeat]).value))
        #expect(try close(liquid.heatCapacity * molar, #require(found.values[.heatCapacityLiquid]).value) && liquid.viscosity == found.values[.viscosity]?.value)
        #expect(liquid.conductivity == found.values[.conductivity]?.value && liquid.boiling == found.values[.boiling]?.value)
        let formed = try #require(found.values[.formationEnthalpy]).value
        #expect(try close(ethanol.formationEnthalpy(asLiquid: false), formed) && close(ethanol.formationEnthalpy(asLiquid: true), formed - liquid.evaporationHeat * molar))
        #expect(ChemSubstances.all.allSatisfy { $0.estimated.isEmpty })
    }
}
