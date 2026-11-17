import CrucibleCore
import Foundation
import Testing

@testable import CrucibleChem

/// A substance of one's own as a component: read into the substance its structure or its formula makes, with what was typed.
@Suite struct ChemKindsTests {
    private var registry: ComponentRegistry {
        var registry = ComponentRegistry()
        do { try ChemKinds.register(in: &registry) } catch { Issue.record("\(error)") }
        return registry
    }

    private func substance(_ values: [ParamKey: ParamValue], name: String = "Своё") throws -> ChemSubstance {
        let graph = try ModelGraph().applying(.add(Component(id: "sub1", kind: "substance", name: name, values: values)), registry: registry).graph
        return try ChemKinds.substance(of: "sub1", in: graph, registry: registry)
    }

    @Test func aStructureIsEstimatedUnderTheComponentsName() throws {
        // Isobutanol by its SMILES: the substance its estimates make, named as the component and found by its id too.
        let found = try substance(["structure": .text(" CC(C)CO ")], name: "Изобутанол")
        let direct = try ChemEstimates(try ChemStructure(smiles: "CC(C)CO")).substance(name: "Изобутанол", aliases: ["sub1"])
        #expect(found == direct && found.formula == [.C: 4, .H: 10, .O: 1] && found.estimated[.boiling]?.typed == false && found.liquid != nil)
    }

    @Test func whatIsTypedReplacesItsEstimate() throws {
        // Each typed value in SI; 0 is "not typed". A heat of formation is typed with its flag, since it may be 0 itself.
        let typed = try substance([
            "structure": .text("CC(C)CO"), "boilingPoint": .number(381), "heatingValue": .number(33.0e6), "density": .number(802), "evaporationHeat": .number(580e3),
            "liquidHeatCapacity": .number(2440), "viscosity": .number(3.95e-3), "conductivity": .number(0.134), "freezingPoint": .number(165),
        ])
        let molar = typed.molarMass
        #expect(typed.estimated[.boiling] == .typed(381) && typed.estimated[.density] == .typed(802) && typed.estimated[.evaporationHeat] == .typed(580e3 * molar))
        #expect(typed.estimated[.heatCapacityLiquid] == .typed(2440 * molar) && typed.estimated[.viscosity] == .typed(3.95e-3) && typed.estimated[.conductivity] == .typed(0.134))
        #expect(typed.estimated[.formationEnthalpyLiquid]?.typed == true && typed.liquid?.freezing == 165 && typed.liquid?.boiling == 381)
        let formed = try substance(["structure": .text("CC(C)CO"), "formationKnown": .flag(true), "formationHeat": .number(-283.8e3)])
        #expect(formed.estimated[.formationEnthalpy] == .typed(-283.8e3))
        // The number without its flag is not taken, and nothing typed leaves every number an estimate.
        let unflagged = try substance(["structure": .text("CC(C)CO"), "formationHeat": .number(-283.8e3)])
        #expect(unflagged.estimated[.formationEnthalpy]?.typed == false && unflagged.estimated.values.allSatisfy { !$0.typed })
    }

    @Test func aFormulaAloneIsALiquidWhenItsDensityAndHeatOfEvaporationAreTyped() throws {
        // Methyl oleate by its formula with its density, heat of evaporation and heating value typed; without the two it is a gas.
        let liquid = try substance(["formula": .text("C19H36O2"), "density": .number(874), "evaporationHeat": .number(250e3), "heatingValue": .number(37.5e6)])
        #expect(liquid.formula == [.C: 19, .H: 36, .O: 2] && liquid.liquid?.density == 874 && liquid.estimated[.formationEnthalpyLiquid]?.typed == true)
        let direct = try ChemFormula("C19H36O2", liquid: .init(density: 874, evaporationHeat: 250e3), lowerHeatingValue: 37.5e6).substance(name: "Своё", aliases: ["sub1"])
        #expect(liquid == direct)
        let gas = try substance(["formula": .text("C3H8")])
        #expect(gas.liquid == nil && gas.gas != nil && gas.estimated[.formationEnthalpy]?.typed == false)
        #expect(try substance(["formula": .text("C3H8"), "density": .number(500)]).liquid == nil)
        // A structure, when both are given, is what counts.
        #expect(try substance(["structure": .text("CCO"), "formula": .text("C3H8")]).formula == [.C: 2, .H: 6, .O: 1])
    }

    @Test func whatCannotBeReadIsSaidWithTheComponent() throws {
        #expect(throws: ChemKinds.Problem("substance sub1 has neither a structure nor a formula yet: give its SMILES, like CCO for ethanol")) { try substance([:]) }
        #expect(throws: ChemKinds.Problem("substance sub1: a carbon here fits no group (methane is in the table)")) { try substance(["structure": .text("C")]) }
        #expect(throws: ChemKinds.Problem("substance sub1: the estimates from a formula are for compounds of carbon")) { try substance(["formula": .text("H2O")]) }
        let graph = try ModelGraph().applying(.add(Component(id: "sub1", kind: "substance", name: "Своё")), registry: registry).graph
        #expect(throws: ChemKinds.Problem("there is no component other")) { try ChemKinds.substance(of: "other", in: graph, registry: registry) }
    }

    @Test func theTypedValuesAreReadInTheirUnits() throws {
        // Each measured value typed as a person writes it, in its unit or with none (then its display unit): SI comes out.
        let cases: [(String, String, Double)] = [
            ("boilingPoint", "108 °C", 381.15), ("heatingValue", "33 МДж/кг", 33e6), ("heatingValue", "33", 33e6), ("formationHeat", "-283,8 кДж/моль", -283_800),
            ("density", "802 кг/м³", 802), ("density", "802 kg/m3", 802), ("evaporationHeat", "580 кДж/кг", 580e3), ("liquidHeatCapacity", "2440 Дж/(кг·К)", 2440),
            ("liquidHeatCapacity", "2.44 kJ/(kg*K)", 2440), ("viscosity", "3,95 мПа·с", 3.95e-3), ("viscosity", "3.95 cP", 3.95e-3), ("viscosity", "0.00395 Pa*s", 3.95e-3),
            ("conductivity", "0,134 Вт/(м·К)", 0.134), ("freezingPoint", "-108 °C", 165.15),
        ]
        for (key, text, si) in cases {
            let parameter = try #require(ChemKinds.substance.parameters.first { $0.key.raw == key })
            guard case .number(let value) = try parameter.domain.value(from: text) else { Issue.record("\(key) \(text)"); continue }
            #expect(abs(value - si) <= 1e-9 * abs(si), "\(key) \(text): \(value)")
        }
        // The structure and the formula are words, typed as written.
        for (key, text) in [("structure", "CC(C)CO"), ("formula", "C4H10O")] {
            let parameter = try #require(ChemKinds.substance.parameters.first { $0.key.raw == key })
            #expect(try parameter.domain.value(from: " \(text) ") == .text(text), "\(key)")
        }
    }

    @Test func theSameMoleculeGivesTheSameNumbersEveryTime() throws {
        // A dictionary's order changes from one copy to the next (its seed comes from where it lies in memory, so the copies are kept
        // alive together); the sums over atoms and groups must not: twenty readings of one molecule of many groups, and of one formula
        // of fractional atoms, agree to the last digit.
        let smiles = "CC(C)CC(=O)OCC1CCOC1c1ccc(Cl)cc1N"
        let readings = try (0..<20).map { _ in try ChemEstimates(try ChemStructure(smiles: smiles)) }
        #expect(readings.allSatisfy { $0.values == readings[0].values && $0.substance(name: "one") == readings[0].substance(name: "one") })
        let formulas = try (0..<20).map { _ in try ChemFormula("CH1.9O0.02N0.01Cl0.003", liquid: nil, lowerHeatingValue: 40e6) }
        #expect(formulas.allSatisfy { $0.molarMass == formulas[0].molarMass && $0.values == formulas[0].values })
    }

    @Test func everyNameOfASubstanceParameterFindsIt() throws {
        // The kind has its thirteen parameters, each found by its Russian and English names, and every measured value starts untyped.
        let spec = ChemKinds.substance
        #expect(spec.parameters.count == 13 && Set(spec.parameters.map(\.key.raw)).count == 13)
        let graph = try ModelGraph().applying(.add(Component(id: "sub1", kind: "substance", name: "Своё")), registry: registry).graph
        let component = try #require(graph.components["sub1"])
        for parameter in spec.parameters {
            for name in parameter.names.values.flatMap({ $0 }) {
                #expect(graph.parameter(named: name, of: component, registry: registry)?.key == parameter.key, "\(name)")
            }
        }
        let read = ComponentValues(graph: graph, registry: registry, id: "sub1")
        #expect(read.number("share") == 1 && read.number("density") == 0 && read.text("structure").isEmpty && !read.flag("formationKnown"))
    }
}
