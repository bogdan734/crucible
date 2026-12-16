import CrucibleChem
import CrucibleCore
import Foundation

/// The tool that makes a substance of one's own from its structure or its formula and says what it is like, each number with its spread.
extension ToolBox {
    static var chemTools: [Tool] { [substanceTool, flameSpeedTool] }

    static let substanceTool = Tool(
        spec: ToolSpec(
            name: "substance",
            description: """
                A substance of one's own, of carbon, hydrogen, oxygen, nitrogen and chlorine, from its structure as SMILES (ethanol \
                CCO, isooctane CC(C)CC(C)(C)C, toluene Cc1ccccc1, methyl acetate COC(C)=O, nitromethane C[N+](=O)[O-]) or, when the \
                structure is not known, from its formula alone (C19H36O2). What the table of substances lacks is estimated, each \
                number with its spread, the typical miss (seven to nine estimates in ten land inside it; it is no bound): from a \
                structure, by Joback's groups and the rules hung on them, the boiling point (±15 K), the critical point, the heat of \
                formation (±10 kJ/mol; ±35 for rings that are not aromatic, fused rings, fewer than three carbons and carbons with \
                two groups of other atoms), the gas's heat capacity (±3 %), and for a liquid the heat of evaporation (±8 %), the \
                density (±5 %; ±15 % past twelve atoms, where it runs high), the heat capacity (±5 %, wider for alcohols, acids and \
                amines), the viscosity (±25 %) and the conductivity (±15 %); from a formula alone the heating value by Boie's rule \
                (±3 %) and the heat capacities from its atoms, with the liquid's density and heat of evaporation typed. Withheld, \
                with the reason in the answer: the heat of formation across N–N, O–O and N–O bonds and for amides (type it, or the \
                heating value); the freezing point always; the viscosity of a liquid with two or more OH groups. typed: measured \
                values that replace the estimates (boilingC, lowerHeatingValueMJkg or formationKJmol, densityKgM3, evaporationKJkg, \
                liquidHeatCapacityJkgK, viscosityMPas, conductivityWmK, freezingC); a typed boiling point makes the critical point \
                and the liquid's numbers better. Octane and cetane numbers are never estimated. Nothing here says how safe a \
                compound is to make, keep or handle. With name it is kept in the project as a component of kind substance; with \
                fuel, the id of a fuel component, it is put under that fuel with share (by the fuel's basis) and burnt in it: then \
                engine_bench and fuel_properties count it. substance: the id of one kept before, to read it again or change what \
                is typed.
                """,
            parameters: schema(
                [
                    "smiles": "the structure as SMILES", "formula": "the formula, when the structure is not known", "name": "a name: the substance is kept in the project",
                    "fuel": "id of a fuel component to put it under", "substance": "id of a substance component kept before",
                ], required: [],
                extra: [
                    "share": ["type": "number", "description": "its share in the fuel, by the fuel's basis; 1 if left out"],
                    "typed": ["type": "object", "description": "measured values: boilingC, lowerHeatingValueMJkg, formationKJmol, densityKgM3, evaporationKJkg, liquidHeatCapacityJkgK, viscosityMPas, conductivityWmK, freezingC"],
                ]))
    ) { box, arguments, turn in
        try box.substance(arguments, turn: turn)
    }

    /// The typed values a call may give, each with the parameter it sets and what turns its number into SI.
    private static let typedMembers: [(member: String, key: String, toSI: @Sendable (Double) -> Double)] = [
        ("boilingC", "boilingPoint", { $0 + 273.15 }), ("lowerHeatingValueMJkg", "heatingValue", { $0 * 1e6 }), ("formationKJmol", "formationHeat", { $0 * 1e3 }),
        ("densityKgM3", "density", { $0 }), ("evaporationKJkg", "evaporationHeat", { $0 * 1e3 }), ("liquidHeatCapacityJkgK", "liquidHeatCapacity", { $0 }),
        ("viscosityMPas", "viscosity", { $0 * 1e-3 }), ("conductivityWmK", "conductivity", { $0 }), ("freezingC", "freezingPoint", { $0 + 273.15 }),
    ]

    /// The values a call sets on a substance component: its structure or formula, its share, and what is typed.
    private func substanceValues(_ arguments: JSONValue) throws -> [ParamKey: ParamValue] {
        var values: [ParamKey: ParamValue] = [:]
        if let smiles = arguments["smiles"]?.string { values["structure"] = .text(smiles) }
        if let formula = arguments["formula"]?.string { values["formula"] = .text(formula) }
        if let share = arguments["share"]?.number {
            guard share >= 0, share <= 1 else { throw Failure("share is 0 to 1") }
            values["share"] = .number(share)
        }
        guard let typed = arguments["typed"] else { return values }
        guard case .object(let members) = typed else { throw Failure("typed is an object of measured values, like {\"boilingC\": 108}") }
        for (member, value) in members {
            guard let known = Self.typedMembers.first(where: { $0.member == member }) else {
                throw Failure("typed.\(member) is not known; the measured values are \(Self.typedMembers.map(\.member).joined(separator: ", "))")
            }
            guard let number = value.number else { throw Failure("typed.\(member) must be a number") }
            values[ParamKey(known.key)] = .number(known.toSI(number))
            if known.key == "formationHeat" { values["formationKnown"] = .flag(true) }
        }
        return values
    }

    func substance(_ arguments: JSONValue, turn: UUID) throws -> JSONValue {
        let values = try substanceValues(arguments)
        var component: Component
        var kept = false
        if arguments["substance"]?.string != nil {
            component = try self.component(arguments, "substance")
            guard component.kind == ChemKinds.substance.kind else { throw Failure("\(component.id.raw) is a \(component.kind), not a substance") }
            for (key, value) in values.sorted(by: { $0.key.raw < $1.key.raw }) { try apply(.set(component.id, key, value), turn: turn, component: component.id, key: key) }
            component = try self.component(arguments, "substance")
            kept = true
        } else {
            guard values["structure"] != nil || values["formula"] != nil else { throw Failure("give smiles, the structure, or formula; or substance, the id of one kept before") }
            var parent: ComponentID?
            if arguments["fuel"]?.string != nil {
                let fuel = try self.component(arguments, "fuel")
                guard fuel.kind == "fuel" else { throw Failure("\(fuel.id.raw) is a \(fuel.kind), not a fuel: put a fuel component under the engine first") }
                parent = fuel.id
            }
            let name = arguments["name"]?.string
            kept = name != nil || parent != nil
            component = Component(id: store.graph.freshID(prefix: "substance"), kind: ChemKinds.substance.kind, name: name ?? "Вещество", parent: parent, values: values)
            if kept { try apply(.add(component), turn: turn, component: component.id) }
        }
        // Read through a graph that holds it, kept or not, so that the kind's defaults apply.
        var graph = store.graph
        if !kept {
            do { graph = try graph.applying(.add(component), registry: store.registry).graph } catch { throw Failure(describe(error)) }
        }
        let found: ChemSubstance
        do { found = try ChemKinds.substance(of: component.id, in: graph, registry: store.registry) } catch { throw Failure("\(error)") }
        var answer = Self.substanceAnswer(found, structure: ComponentValues(graph: graph, registry: store.registry, id: component.id).text("structure"))
        if kept { answer["id"] = .string(component.id.raw) }
        if let parent = component.parent { answer["fuel"] = .string(parent.raw) }
        return .object(answer)
    }

    /// What a substance of one's own is like, in the units the chat speaks: each number with its spread, or as typed; what is
    /// withheld, with the reason.
    static func substanceAnswer(_ substance: ChemSubstance, structure: String) -> [String: JSONValue] {
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        let molar = substance.molarMass
        /// The property's name in the answer and how its SI number and spread are shown: a scale, and for a temperature the shift.
        let shown: [(ChemProperty, String, Double, Double)] = [
            (.boiling, "boilingC", 1, -273.15), (.criticalTemperature, "criticalTemperatureC", 1, -273.15), (.criticalPressure, "criticalPressureBar", 1e-5, 0),
            (.formationEnthalpy, "formationGasKJmol", 1e-3, 0), (.formationEnthalpyLiquid, "formationLiquidKJmol", 1e-3, 0), (.heatCapacityGas, "gasHeatCapacityJkgK", 1 / molar, 0),
            (.evaporationHeat, "evaporationKJkg", 1e-3 / molar, 0), (.density, "densityKgM3", 1, 0), (.heatCapacityLiquid, "liquidHeatCapacityJkgK", 1 / molar, 0),
            (.viscosity, "viscosityMPas", 1e3, 0), (.conductivity, "conductivityWmK", 1, 0),
        ]
        var numbers: [String: JSONValue] = [:]
        for (property, name, scale, shift) in shown {
            guard let estimate = substance.estimated[property] else { continue }
            numbers[name] = estimate.typed
                ? ["value": rounded(estimate.value * scale + shift), "typed": true] : ["value": rounded(estimate.value * scale + shift), "spread": rounded(estimate.spread * scale)]
        }
        // Elements in the table's order, a count of one left out, fractions with a point whatever the locale.
        let formula = ChemElement.allCases.compactMap { element in substance.formula[element].map { "\(element.rawValue)\($0 == 1 ? "" : String(format: "%g", $0))" } }.joined()
        var withheld: [String: JSONValue] = ["freezingC": "never estimated: a group method misses it by 25 K on average and by over 100 K for a symmetric molecule; type it"]
        if let freezing = substance.liquid?.freezing {
            numbers["freezingC"] = ["value": rounded(freezing - 273.15), "typed": true]
            withheld["freezingC"] = nil
        }
        var answer: [String: JSONValue] = ["name": .string(substance.name), "formula": .string(formula), "molarMassG": rounded(molar * 1000), "source": .string(substance.source)]
        if !structure.isEmpty, let cut = try? ChemGroups(try ChemStructure(smiles: structure)) {
            answer["groups"] = .object(Dictionary(uniqueKeysWithValues: cut.counts.map { ($0.key.rawValue, .number(Double($0.value))) }))
            if substance.estimated[.formationEnthalpy] == nil {
                withheld["formationGasKJmol"] = .string(
                    "the bonds \(Set(cut.uncovered).sorted().joined(separator: ", ")) are outside the groups' thermochemistry, where the estimate would miss by 70 to 150 kJ/mol: "
                        + "type formationKJmol or lowerHeatingValueMJkg, without which it cannot be burnt")
            }
            let hydroxyls = [ChemGroup.alcohol, .phenol, .acid].reduce(0) { $0 + (cut.counts[$1] ?? 0) }
            if substance.liquid != nil, substance.estimated[.viscosity] == nil {
                withheld["viscosityMPas"] = hydroxyls >= 2
                    ? "a liquid with two or more OH groups: the group estimate misses by half and worse; type it" : "a group of this molecule has no viscosity in the table; type it"
            }
            if cut.counts[.nitro] != nil || !cut.uncovered.isEmpty {
                answer["caution"] = "these estimates say nothing of how safe the compound is to make, keep or handle: nitro groups and bonds between nitrogen and oxygen atoms can make it unstable"
            }
        }
        answer["state"] = substance.liquid == nil ? "gas at room temperature" : "liquid"
        answer["estimates"] = .object(numbers)
        answer["withheld"] = .object(withheld)
        return answer
    }
}
