import Foundation
import Testing

@testable import CrucibleChem

/// A fuel known by its formula alone: reading it, the three published rules it rests on, the port against the prototype's file, and
/// the heating value coming back through a fuel.
@Suite struct ChemFormulaTests {
    private func close(_ ours: Double, _ theirs: Double, _ tolerance: Double = 1e-9) -> Bool { abs(ours - theirs) <= tolerance * max(abs(theirs), 1e-300) }

    private func fuel(_ formula: ChemFormula) -> ChemFuel {
        ChemFuel(name: "own", mixture: ChemMixture([(formula.substance(name: "own"), 1)], basis: .mass), state: formula.liquid == nil ? .gas : .liquid, source: "test")
    }

    @Test func aFormulaIsReadAsItsAtoms() throws {
        // An element may come more than once, its number may be a fraction, spaces are passed over.
        #expect(try ChemFormula.read("C19H36O2") == [.C: 19, .H: 36, .O: 2] && ChemFormula.read("CH3OH") == [.C: 1, .H: 4, .O: 1])
        #expect(try ChemFormula.read("CH1.9O0.02") == [.C: 1, .H: 1.9, .O: 0.02] && ChemFormula.read("C2H5Cl") == [.C: 2, .H: 5, .Cl: 1])
        #expect(try ChemFormula.read(" C 2 H 6 ") == [.C: 2, .H: 6] && ChemFormula.read("C6H7N") == [.C: 6, .H: 7, .N: 1] && ChemFormula.read("HCOOH") == [.C: 1, .H: 2, .O: 2])
        let refused: [(String, String)] = [
            ("", "the estimates from a formula are for compounds of carbon"), ("H2O", "the estimates from a formula are for compounds of carbon"),
            ("C2H6S", "'S' is not read in a formula: the elements are C, H, O, N and Cl"), ("c2h6", "'c' is not read in a formula: the elements are C, H, O, N and Cl"),
            ("C(CH3)4", "'(' is not read in a formula: the elements are C, H, O, N and Cl"), ("C2H-1", "'-' is not read in a formula: the elements are C, H, O, N and Cl"),
            ("C0H4", "a number of atoms must be above 0"), ("C2H6..", "'6..' is no number of atoms"), ("CHe", "'e' is not read in a formula: the elements are C, H, O, N and Cl"),
            ("CAr", "'A' is not read in a formula: the elements are C, H, O, N and Cl"),
        ]
        for (text, reason) in refused { #expect(throws: ChemStructure.Problem(reason), "\(text)") { try ChemFormula.read(text) } }
    }

    @Test func theThreeRulesGiveTheirPublishedExamples() {
        // Lastovka and Shaw: n-decane's gas at 1000 K, 3730.28 J/(kg·K). Dadgostar and Shaw: 1802.53 J/(kg·K) at 355.6 K and 0.139 mol
        // of atoms a gram. Boie: Perry's tire rubber, 80.33 % C, 7.66 % H, 0.35 % N and 10.79 % O, 35 560.1 J/g without its sulphur.
        #expect(close(ChemFormula.lastovkaShaw(1000, atomsPerGram: 0.22491) * 1000, 3730.2807601773725))
        #expect(close(ChemEstimates.dadgostarShaw(355.6, atomsPerGram: 0.139) * 1000, 1802.5291501191516))
        #expect(abs(ChemFormula.boie(massShares: [.C: 0.8033, .H: 0.0766, .N: 0.0035, .O: 0.1079]) / 1e3 - 35_560.1) < 0.05)
    }

    @Test func thePortGivesThePrototypesNumbers() throws {
        // Each case of the prototype's file: its refusal in the same words, or its atoms, its lower heating value with its spread (read
        // back through a fuel), its heat capacities, and the gas's heat capacity at six temperatures to 1e-8.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/chem_formula_estimates.json")
        let file = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let cases = try #require(file["cases"] as? [[String: Any]])
        #expect(cases.count == 18)
        for expected in cases {
            let text = try #require(expected["formula"] as? String)
            let liquid = (expected["liquid"] as? [Double]).map { ChemFormula.Liquid(density: $0[0], evaporationHeat: $0[1]) }
            let heating = expected["heating"] as? Double
            if let reason = expected["refused"] as? String {
                #expect(throws: ChemStructure.Problem(reason), "\(text)") { try ChemFormula(text, liquid: liquid, lowerHeatingValue: heating) }
                continue
            }
            let found = try ChemFormula(text, liquid: liquid, lowerHeatingValue: heating)
            let atoms = try #require(expected["atoms"] as? [String: Double])
            #expect(try Dictionary(uniqueKeysWithValues: found.atoms.map { ($0.key.rawValue, $0.value) }) == atoms && close(found.molarMass, #require(expected["molarMass"] as? Double)))
            func pair(_ key: String) throws -> (value: Double, spread: Double) {
                let both = try #require(expected[key] as? [Any], "\(text) \(key)")
                return (try #require(both[0] as? Double), try #require(both[1] as? Double))
            }
            let lower = try pair("lowerHeatingValue"), formed = try #require(found.values[liquid == nil ? .formationEnthalpy : .formationEnthalpyLiquid])
            #expect(try close(fuel(found).lowerHeatingValue(), lower.value) && close(formed.spread / found.molarMass, lower.spread, 1e-9) && formed.typed == (heating != nil), "\(text)")
            let gasHeat = try pair("heatCapacityGas"), ours = try #require(found.values[.heatCapacityGas])
            #expect(close(ours.value, gasHeat.value, 1e-8) && close(ours.spread, gasHeat.spread, 1e-8), "\(text)")
            let gas = try #require(found.substance(name: text).gas)
            for (temperature, value) in try #require(expected["gasHeatCapacityAt"] as? [String: Double]) {
                #expect(try close(gas.heatCapacity(#require(Double(temperature))), value, 1e-8), "\(text) at \(temperature) K")
            }
            guard liquid != nil else {
                #expect(found.values[.heatCapacityLiquid] == nil && found.values[.density] == nil && found.substance(name: text).liquid == nil)
                continue
            }
            let liquidHeat = try pair("heatCapacityLiquid"), theirs = try #require(found.values[.heatCapacityLiquid])
            #expect(close(theirs.value, liquidHeat.value) && close(theirs.spread, liquidHeat.spread), "\(text)")
            #expect(try found.values[.density] == .typed(pair("density").value) && close(#require(found.values[.evaporationHeat]).value, pair("evaporationHeat").value))
        }
    }

    @Test func theHeatingValueFollowsTheFormulaOrWhatIsTyped() throws {
        // Heptane by Boie: 44.15 MJ/kg lower, within 1 % of its 44.6, with 3 % of the higher value as its spread; methyl oleate typed at
        // 37.5 MJ/kg comes back to 1e-9 with no spread. A formula past 45 % of oxygen has a tenth; one with nitrogen and oxygen, or
        // with chlorine, is refused until its heating value is typed.
        let heptane = try ChemFormula("C7H16", liquid: .init(density: 680, evaporationHeat: 365e3))
        let lower = try fuel(heptane).lowerHeatingValue(), formed = try #require(heptane.values[.formationEnthalpyLiquid])
        #expect(abs(lower / 44.6e6 - 1) < 0.012 && !formed.typed && abs(formed.spread / heptane.molarMass / lower - 0.0324) < 0.001)
        let oleate = try ChemFormula("C19H36O2", liquid: .init(density: 874, evaporationHeat: 250e3), lowerHeatingValue: 37.5e6)
        #expect(try close(fuel(oleate).lowerHeatingValue(), 37.5e6) && oleate.values[.formationEnthalpyLiquid]?.typed == true && oleate.values[.formationEnthalpyLiquid]?.spread == 0)
        // The gas's heat of formation lies the typed heat of evaporation above the liquid's, with the same spread.
        let gas = try #require(heptane.values[.formationEnthalpy])
        #expect(close(gas.value, formed.value + 365e3 * heptane.molarMass) && gas.spread == formed.spread)
        let acid = try ChemFormula("C2H4O2", liquid: .init(density: 1049, evaporationHeat: 395e3)), methanol = try ChemFormula("CH4O", liquid: .init(density: 792, evaporationHeat: 1168e3))
        func share(_ formula: ChemFormula) throws -> Double {
            let formed = try #require(formula.values[.formationEnthalpyLiquid]), shares = Dictionary(uniqueKeysWithValues: formula.atoms.map { ($0.key, $0.key.atomicMass * $0.value / formula.molarMass) })
            return formed.spread / formula.molarMass / ChemFormula.boie(massShares: shares)
        }
        #expect(try close(share(acid), 0.10) && close(share(methanol), 0.10) && close(share(heptane), 0.03))
        #expect(throws: ChemStructure.Problem("a formula with both nitrogen and oxygen may be a nitro compound, which the heating-value rule misses by a third: type its heating value")) {
            try ChemFormula("CH3NO2", liquid: .init(density: 1137, evaporationHeat: 600e3))
        }
        #expect(throws: ChemStructure.Problem("the heating-value rule has no term for chlorine: type the heating value")) { try ChemFormula("C2H5Cl", liquid: nil) }
        #expect(try ChemFormula("CH3NO2", liquid: .init(density: 1137, evaporationHeat: 600e3), lowerHeatingValue: 10.5e6).values[.formationEnthalpyLiquid]?.typed == true)
        #expect(try ChemFormula("C2H5Cl", liquid: nil, lowerHeatingValue: 19e6).values[.formationEnthalpy]?.typed == true)
        // A gas has its heat of formation and nothing of a liquid.
        let propane = try ChemFormula("C3H8", liquid: nil)
        #expect(propane.values[.formationEnthalpyLiquid] == nil && propane.values[.formationEnthalpy] != nil && propane.substance(name: "propane").liquid == nil)
        #expect(try abs(fuel(propane).lowerHeatingValue() / 46.35e6 - 1) < 0.025)
    }

    @Test func theGasFitFollowsTheRuleAndHasNoEntropy() throws {
        // The two quartics follow Lastovka and Shaw within 0.2 % from 200 to 1200 K; above, the heat capacity is led to its classical
        // limit, 3N − 2, as a structure's is; the enthalpy passes each joint without a step; the fit has no entropy to give.
        let heptane = try ChemFormula("C7H16", liquid: nil), grams = heptane.molarMass * 1000, alpha = 23 / grams
        let gas = try #require(heptane.substance(name: "heptane").gas)
        #expect(gas.ranges == [200, 500, 1200, 6000] && gas.coefficients.allSatisfy { $0.count == 6 })
        for temperature in stride(from: 200.0, through: 1200, by: 25) {
            let rule = ChemFormula.lastovkaShaw(temperature, atomsPerGram: alpha) * grams
            #expect(try abs(gas.heatCapacity(temperature) / rule - 1) < 0.002, "\(temperature) K")
        }
        #expect(try close(gas.heatCapacity(6000), (3 * 23 - 2) * NASA7.gasConstant, 1e-9) && gas.heatCapacity(3000) < gas.heatCapacity(6000) && gas.heatCapacity(1300) > gas.heatCapacity(1200))
        for joint in [500.0, 1200] { #expect(try abs(gas.enthalpy(joint + 1e-6) - gas.enthalpy(joint - 1e-6)) < 1e-2, "\(joint) K") }
        #expect(throws: ChemError.noEntropy) { try gas.entropy(298.15) }
        // Against the table's own heptane the formula's heat capacity is within 5 % from 300 to 1000 K, its spread.
        let table = try #require(ChemSubstances.named("C7H16")?.gas)
        for temperature in [300.0, 600, 1000] { #expect(try abs(gas.heatCapacity(temperature) / table.heatCapacity(temperature) - 1) < 0.05) }
        let (plain, mixed) = (try #require(heptane.values[.heatCapacityGas]), try #require(ChemFormula("C2H6O", liquid: nil).values[.heatCapacityGas]))
        #expect(close(plain.spread / plain.value, 0.05) && close(mixed.spread / mixed.value, 0.15))
    }

    @Test func aLiquidsHeatCapacityIsDadgostarAndShaws() throws {
        // Per mole at 298.15 K, with a tenth for a hydrocarbon and a quarter for anything with other atoms; the substance carries it per
        // kilogram beside the typed density and heat of evaporation.
        let heptane = try ChemFormula("C7H16", liquid: .init(density: 680, evaporationHeat: 365e3)), grams = heptane.molarMass * 1000
        let heat = try #require(heptane.values[.heatCapacityLiquid])
        #expect(close(heat.value, ChemEstimates.dadgostarShaw(298.15, atomsPerGram: 23 / grams) * grams) && close(heat.spread / heat.value, 0.10))
        let ethanol = try #require(ChemFormula("C2H6O", liquid: .init(density: 789, evaporationHeat: 918e3)).values[.heatCapacityLiquid])
        #expect(close(ethanol.spread / ethanol.value, 0.25))
        let substance = heptane.substance(name: "my heptane", aliases: ["гептан мой"]), liquid = try #require(substance.liquid)
        #expect(liquid.density == 680 && liquid.evaporationHeat == 365e3 && close(liquid.heatCapacity * heptane.molarMass, heat.value) && liquid.viscosity == nil && liquid.boiling == nil)
        #expect(substance.name == "my heptane" && substance.aliases == ["гептан мой"] && substance.formula == [.C: 7, .H: 16] && substance.estimated == heptane.values)
        #expect(heptane.values[.density] == .typed(680) && heptane.values[.evaporationHeat] == .typed(365e3 * heptane.molarMass))
    }
}
