import CrucibleChem
import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

/// `substance`: a substance of one's own from its structure or formula, said with its spreads, kept in the project and burnt in a fuel.
@MainActor @Suite struct ChemToolsTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let tools: ToolBox

    init() throws {
        tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    /// The first item of a list.
    private func first(_ value: JSONValue?) -> JSONValue? {
        guard case .array(let items)? = value else { return nil }
        return items.first
    }

    @Test func aStructureIsSaidWithItsSpreads() async throws {
        // Isobutanol: its formula and groups, each estimate with its spread, the freezing point withheld; nothing is kept in the project.
        let before = store.graph.components.count
        let found = await call("substance", ["smiles": "CC(C)CO"])
        #expect(found["error"] == nil && found["id"] == nil && store.graph.components.count == before, "\(found)")
        #expect(found["formula"]?.string == "C4H10O" && abs(number(found["molarMassG"]) - 74.12) < 0.01 && found["state"]?.string == "liquid")
        #expect(found["groups"] == ["-CH3 (chain)": 2, ">CH- (chain)": 1, "-CH2- (chain)": 1, "-OH (alcohol)": 1])
        let estimates = try #require(found["estimates"])
        #expect(abs(number(estimates["boilingC"]?["value"]) - 115.45) < 0.1 && number(estimates["boilingC"]?["spread"]) == 15)
        #expect(abs(number(estimates["formationGasKJmol"]?["value"]) + 283.4) < 0.1 && number(estimates["formationGasKJmol"]?["spread"]) == 10)
        let density = number(estimates["densityKgM3"]?["value"])
        #expect(abs(density - 831) < 2 && abs(number(estimates["densityKgM3"]?["spread"]) / density - 0.05) < 1e-3)
        #expect(estimates["freezingC"] == nil && found["withheld"]?["freezingC"]?.string?.contains("never estimated") == true && found["caution"] == nil)
        // Every number as the estimates have it, in the chat's units, to the four figures the answer gives.
        let direct = try ChemEstimates(try ChemStructure(smiles: "CC(C)CO")), molar = direct.molarMass
        let shown: [(String, ChemProperty, Double)] = [
            ("criticalPressureBar", .criticalPressure, 1e-5), ("gasHeatCapacityJkgK", .heatCapacityGas, 1 / molar), ("evaporationKJkg", .evaporationHeat, 1e-3 / molar),
            ("liquidHeatCapacityJkgK", .heatCapacityLiquid, 1 / molar), ("viscosityMPas", .viscosity, 1e3), ("conductivityWmK", .conductivity, 1),
        ]
        for (name, property, scale) in shown {
            let estimate = try #require(direct.values[property])
            #expect(abs(number(estimates[name]?["value"]) / (estimate.value * scale) - 1) < 1e-3 && abs(number(estimates[name]?["spread"]) / (estimate.spread * scale) - 1) < 1e-3, "\(name)")
        }
        #expect(abs(number(estimates["criticalTemperatureC"]?["value"]) - (try #require(direct.values[.criticalTemperature]).value - 273.15)) < 0.1)
    }

    @Test func aTypedValueStandsAsTyped() async throws {
        // Its measured boiling point and density replace the estimates; a measured freezing point is no longer withheld.
        let typed: JSONValue = [
            "boilingC": 107.9, "densityKgM3": 802, "freezingC": -108, "evaporationKJkg": 580, "liquidHeatCapacityJkgK": 2440, "viscosityMPas": 3.95, "conductivityWmK": 0.134,
        ]
        let found = await call("substance", ["smiles": "CC(C)CO", "typed": typed])
        let estimates = try #require(found["estimates"])
        #expect(estimates["boilingC"] == ["value": 107.9, "typed": true] && estimates["densityKgM3"] == ["value": 802, "typed": true], "\(estimates)")
        #expect(estimates["evaporationKJkg"] == ["value": 580, "typed": true] && estimates["liquidHeatCapacityJkgK"] == ["value": 2440, "typed": true], "\(estimates)")
        #expect(estimates["viscosityMPas"] == ["value": 3.95, "typed": true] && estimates["conductivityWmK"] == ["value": 0.134, "typed": true], "\(estimates)")
        #expect(estimates["freezingC"] == ["value": -108, "typed": true] && found["withheld"]?["freezingC"] == nil)
        // A heating value typed fixes the liquid's heat of formation.
        let burnt = await call("substance", ["smiles": "CC(C)CO", "typed": ["lowerHeatingValueMJkg": 33.0]])
        #expect(burnt["estimates"]?["formationLiquidKJmol"]?["typed"] == true && burnt["estimates"]?["formationGasKJmol"]?["spread"] != nil, "\(burnt)")
        // What burns at 33.0 MJ/kg to CO2 and steam: 4 × −393.51 + 5 × −241.83 + 33.0 × 74.12 = −337.1 kJ/mol as a liquid.
        #expect(abs(number(burnt["estimates"]?["formationLiquidKJmol"]?["value"]) + 337.1) < 0.2, "\(burnt)")
        let wrong = await call("substance", ["smiles": "CC(C)CO", "typed": ["octane": 100]])
        #expect(wrong["error"]?.string?.contains("typed.octane is not known") == true, "\(wrong)")
    }

    @Test func aNamedSubstanceIsKeptAndBurntInAFuel() async throws {
        // Named, it becomes a component; given a fuel, it lies under it with its share, and the fuel's make-up counts it.
        _ = await call("load_preset", ["preset": "i4-1.8"])
        let engine = try #require(store.graph.components.values.first { $0.kind == "engine" })
        let fuel = await call("add_component", ["kind": "fuel", "parent": .string(engine.id.raw), "values": ["part1": "isooctane", "share1": "80 %"]])
        let fuelID = try #require(fuel["id"]?.string)
        let kept = await call("substance", ["smiles": "CC(C)CO", "name": "Изобутанол", "fuel": .string(fuelID), "share": 0.2])
        let id = try #require(kept["id"]?.string)
        #expect(kept["fuel"]?.string == fuelID && store.graph.components[ComponentID(id)]?.parent?.raw == fuelID, "\(kept)")
        #expect(store.graph.components[ComponentID(id)]?.values["structure"] == .text("CC(C)CO") && store.graph.components[ComponentID(id)]?.name == "Изобутанол")
        let blend = await call("fuel_properties", ["parts": [["substance": "isooctane", "share": 0.8], ["substance": .string(id), "share": 0.2]]])
        #expect(blend["error"] == nil && number(blend["heatMJkg"]) > 41 && number(blend["heatMJkg"]) < 43, "\(blend)")
        #expect(number(blend["heatSpreadMJkg"]) > 0.01 && number(blend["heatSpreadMJkg"]) < 0.1 && first(blend["estimated"])?["substance"]?.string == "Изобутанол")
        // Read again by its id, and changed: a measured density typed later.
        let again = await call("substance", ["substance": .string(id), "typed": ["densityKgM3": 802]])
        #expect(again["id"]?.string == id && again["estimates"]?["densityKgM3"] == ["value": 802, "typed": true], "\(again)")
        #expect(store.graph.components[ComponentID(id)]?.values["density"] == .number(802))
        // A typed number is no estimate the fuel names.
        let after = await call("fuel_properties", ["parts": [["substance": "isooctane", "share": 0.8], ["substance": .string(id), "share": 0.2]]])
        let numbers = try #require(first(after["estimated"])?["numbers"])
        #expect(numbers != first(blend["estimated"])?["numbers"] && !"\(numbers)".contains("\"density\""), "\(numbers)")
        // Named alone, it is kept at the top of the project; given a fuel alone, it is kept under it.
        let alone = await call("substance", ["smiles": "CCO", "name": "Спирт"])
        #expect(store.graph.components[ComponentID(try #require(alone["id"]?.string))]?.parent == nil)
        let unnamed = await call("substance", ["smiles": "CCO", "fuel": .string(fuelID), "share": 0.1])
        #expect(store.graph.components[ComponentID(try #require(unnamed["id"]?.string, "\(unnamed)"))]?.parent?.raw == fuelID)
    }

    @Test func aSubstanceMadeOnTheSpotBurnsInFuelProperties() async throws {
        // A part given by its SMILES: its heat with how far the estimates may move it, and which numbers are estimates.
        let pure = await call("fuel_properties", ["parts": [["smiles": "CC(C)CO", "share": 1]]])
        #expect(pure["error"] == nil && abs(number(pure["heatMJkg"]) - 33.1) < 0.2 && abs(number(pure["heatSpreadMJkg"]) - 0.145) < 0.02, "\(pure)")
        #expect(first(pure["estimated"])?["substance"]?.string == "CC(C)CO")
        #expect(first(first(pure["estimated"])?["numbers"])?.string == "boiling")
        // The table's own fuels have no such members.
        let petrol = await call("fuel_properties", ["fuel": "95"])
        #expect(petrol["heatSpreadMJkg"] == nil && petrol["estimated"] == nil)
        let unknown = await call("fuel_properties", ["parts": [["substance": "unobtainium", "share": 1]]])
        #expect(unknown["error"]?.string?.contains("neither in the table") == true, "\(unknown)")
        // A component of another kind is no substance.
        _ = await call("load_preset", ["preset": "i4-1.8"])
        let engine = try #require(store.graph.components.values.first { $0.kind == "engine" })
        let notOne = await call("fuel_properties", ["parts": [["substance": .string(engine.id.raw), "share": 1]]])
        #expect(notOne["error"]?.string?.contains("neither in the table") == true, "\(notOne)")
    }

    @Test func whatIsWithheldIsSaidWithItsReason() async throws {
        // Methylhydrazine's N–N bond: no heat of formation, said why, with the caution; typed, it is there.
        let hydrazine = await call("substance", ["smiles": "CNN"])
        #expect(hydrazine["estimates"]?["formationGasKJmol"] == nil && hydrazine["withheld"]?["formationGasKJmol"]?.string?.contains("N-N") == true, "\(hydrazine)")
        #expect(hydrazine["caution"]?.string?.contains("how safe") == true)
        let typed = await call("substance", ["smiles": "CNN", "typed": ["formationKJmol": 94.6]])
        #expect(typed["estimates"]?["formationGasKJmol"] == ["value": 94.6, "typed": true] && typed["withheld"]?["formationGasKJmol"] == nil, "\(typed)")
        // Glycol: no viscosity for two hydroxyls. Aniline: none in the table for its amine. Nitromethane: the caution.
        let glycol = await call("substance", ["smiles": "OCCO"]), aniline = await call("substance", ["smiles": "Nc1ccccc1"])
        #expect(glycol["withheld"]?["viscosityMPas"]?.string?.contains("two or more OH") == true && aniline["withheld"]?["viscosityMPas"]?.string?.contains("no viscosity in the table") == true)
        let (nitro, ethanol) = (await call("substance", ["smiles": "C[N+](=O)[O-]"]), await call("substance", ["smiles": "CCO"]))
        #expect(nitro["caution"] != nil && ethanol["caution"] == nil)
        // A gas has no liquid's numbers and nothing withheld of them.
        let ether = await call("substance", ["smiles": "COC"])
        #expect(ether["state"]?.string == "gas at room temperature" && ether["estimates"]?["densityKgM3"] == nil && ether["withheld"]?["viscosityMPas"] == nil)
    }

    @Test func aFormulaAloneNeedsItsLiquidsNumbersTyped() async throws {
        // Methyl oleate by its formula, with its density, heat of evaporation and heating value typed: a liquid; without them a gas.
        let typed: JSONValue = ["densityKgM3": 874, "evaporationKJkg": 250, "lowerHeatingValueMJkg": 37.5]
        let oleate = await call("substance", ["formula": "C19H36O2", "typed": typed])
        #expect(oleate["error"] == nil && oleate["formula"]?.string == "C19H36O2" && oleate["state"]?.string == "liquid" && oleate["groups"] == nil, "\(oleate)")
        #expect(oleate["estimates"]?["formationLiquidKJmol"]?["typed"] == true && oleate["estimates"]?["liquidHeatCapacityJkgK"]?["spread"] != nil)
        #expect(oleate["estimates"]?["evaporationKJkg"] == ["value": 250, "typed": true] && oleate["estimates"]?["densityKgM3"] == ["value": 874, "typed": true])
        let bare = await call("substance", ["formula": "C19H36O2"])
        #expect(bare["state"]?.string == "gas at room temperature" && bare["estimates"]?["formationGasKJmol"]?["spread"] != nil)
    }

    @Test func aMistakeIsAnsweredWithWhatWouldWork() async throws {
        let none = await call("substance", [:])
        #expect(none["error"]?.string?.contains("give smiles") == true, "\(none)")
        let broken = await call("substance", ["smiles": "C1CC"])
        #expect(broken["error"]?.string?.contains("a ring or a branch is left open") == true, "\(broken)")
        let methane = await call("substance", ["smiles": "C"])
        #expect(methane["error"]?.string?.contains("methane is in the table") == true)
        _ = await call("load_preset", ["preset": "i4-1.8"])
        let engine = try #require(store.graph.components.values.first { $0.kind == "engine" })
        let wrong = await call("substance", ["smiles": "CCO", "fuel": .string(engine.id.raw)])
        #expect(wrong["error"]?.string?.contains("not a fuel") == true && !store.graph.components.values.contains { $0.kind == "substance" }, "\(wrong)")
        let share = await call("substance", ["smiles": "CCO", "share": 2])
        #expect(share["error"]?.string?.contains("share is 0 to 1") == true)
        let other = await call("substance", ["substance": .string(engine.id.raw)])
        #expect(other["error"]?.string?.contains("not a substance") == true)
    }

    @Test func aStructureIsTypedLikeAnyValueAndTheAppsWordsAreNot() async throws {
        // set_parameter takes the person's words as typed; a CAD part's recipe, which the app writes, stays out of its reach.
        let kept = await call("substance", ["smiles": "CC(C)CO", "name": "Изобутанол"])
        let id = try #require(kept["id"]?.string)
        let set = await call("set_parameter", ["component": .string(id), "key": "structure", "value": " CCO "])
        #expect(set["error"] == nil, "\(set)")
        #expect(store.graph.components[ComponentID(id)]?.values["structure"] == .text("CCO"))
        // Words may be cleared; a number may not be left empty.
        let cleared = await call("set_parameter", ["component": .string(id), "key": "formula", "value": ""])
        #expect(cleared["error"] == nil && store.graph.components[ComponentID(id)]?.values["formula"] == .text(""), "\(cleared)")
        let empty = await call("set_parameter", ["component": .string(id), "key": "density", "value": ""])
        #expect(empty["error"]?.string == "value is required", "\(empty)")
        _ = try store.apply(.add(Component(id: "part1", kind: "cad_part", name: "Деталь")), origin: .user)
        let recipe = await call("set_parameter", ["component": "part1", "key": "recipe", "value": "{}"])
        #expect(recipe["error"]?.string == "recipe is not set by text", "\(recipe)")
    }
}
