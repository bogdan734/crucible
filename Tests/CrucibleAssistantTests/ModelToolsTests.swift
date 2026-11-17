import CrucibleCore
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

@MainActor @Suite struct ModelToolsTests {
    /// A project with one box, "body", and a tool box over it.
    private func project() throws -> (ProjectStore, ToolBox) {
        let store = ProjectStore(registry: ShapeKinds.registry)
        try store.apply(.add(Component(id: "body", kind: "box", name: "Кузов")), origin: .user)
        return (store, ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil))
    }

    private func call(_ tools: ToolBox, _ name: String, _ arguments: JSONValue, turn: UUID = UUID()) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: turn)
    }

    private func value(_ store: ProjectStore, _ id: ComponentID, _ key: ParamKey) -> ParamValue? {
        store.graph.value(of: id, key: key, registry: store.registry)
    }

    /// A call the model wrote as broken JSON reaches the tool with its text under `INVALID_JSON`. The answer says what
    /// is wrong with the call (a model once read "kind is required" and sent the same kind again), and nothing changes.
    @Test func aCallOfBrokenJSONIsAnsweredAsSuch() async throws {
        let (store, tools) = try project()
        let before = store.graph
        let outcome = await call(tools, "add_component", ["INVALID_JSON": "{\"kind\": \"box\", \"values\": {\"sizeX\": \"1 m\"}"])
        #expect(outcome.result["error"]?.string?.contains("not valid JSON") == true)
        #expect(outcome.edits.isEmpty && store.graph == before)
    }

    /// The schemas for an engine that holds the model to them name what the project has: its ids, keys, kinds, presets.
    @Test func strictSpecsNameWhatTheProjectHas() throws {
        let (_, tools) = try project()
        let specs = Dictionary(uniqueKeysWithValues: tools.specs.map { ($0.name, $0) })
        func allowed(_ tool: String, _ argument: String) -> [String]? {
            guard case .array(let names)? = specs[tool]?.strictParameters?["properties"]?[argument]?["enum"] else { return nil }
            return names.compactMap(\.string)
        }
        #expect(allowed("set_parameter", "component") == ["body"])
        #expect(allowed("set_parameter", "key")?.contains("sizeX") == true && allowed("set_parameter", "key")?.contains("radius") == false)
        #expect(allowed("add_component", "kind")?.contains("cylinder") == true && allowed("add_component", "parent") == ["body"])
        #expect(allowed("run", "fidelity") == ["look", "work", "fine", "reference"])
        #expect(allowed("load_preset", "preset")?.isEmpty == false)
        // A substance kept before is named by its id; a fuel is not, the presets of fuel_properties and rocket_engine sharing its name.
        #expect(allowed("substance", "substance") == ["body"] && allowed("substance", "fuel") == nil && allowed("fuel_properties", "fuel") == nil)
        // Prompts keep the plain schema; a tool with no such argument has no strict one.
        #expect(specs["set_parameter"]?.parameters["properties"]?["component"]?["enum"] == nil)
        #expect(specs["find_parameters"]?.strictParameters == nil && specs["undo"]?.strictParameters == nil)
    }

    @Test func setParameterParsesUnits() async throws {
        let (store, tools) = try project()
        let turn = UUID()
        let outcome = await call(tools, "set_parameter", ["component": "body", "key": "sizeX", "value": "450 cm"], turn: turn)
        #expect(outcome.result["error"] == nil)
        #expect(value(store, "body", "sizeX") == .number(4.5))
        #expect(store.journal.last?.origin == .assistant(turn: turn))
        #expect(outcome.edits.map(\.key) == ["sizeX"])
        #expect(outcome.edits.first?.before == .number(1) && outcome.edits.first?.after == .number(4.5))
    }

    @Test func findParametersFindsByName() async throws {
        let (_, tools) = try project()
        let outcome = await call(tools, "find_parameters", ["query": "высота"])
        guard case .array(let hits)? = outcome.result["hits"] else {
            Issue.record("no hits in \(outcome.result)")
            return
        }
        #expect(hits.first?["component"] == "body" && hits.first?["key"] == "sizeZ")
        #expect(hits.first?["value"]?.string?.isEmpty == false)
    }

    /// Words that name a component and no parameter: its parameters are the answer, not an empty list.
    @Test func findParametersByComponentNameListsItsParameters() async throws {
        let (_, tools) = try project()
        let outcome = await call(tools, "find_parameters", ["query": "кузова"])
        guard case .array(let hits)? = outcome.result["hits"] else {
            Issue.record("no hits in \(outcome.result)")
            return
        }
        #expect(hits.count > 5 && hits.allSatisfy { $0["component"] == "body" } && hits.contains { $0["key"] == "sizeX" })
        #expect(outcome.result["note"]?.string?.contains("body") == true)
        let nothing = await call(tools, "find_parameters", ["query": "квантовая запутанность"])
        #expect(nothing.result["hits"] == [] && nothing.result["note"] == nil)
    }

    @Test func addComponentUnderParent() async throws {
        let (store, tools) = try project()
        let outcome = await call(
            tools, "add_component", ["kind": "cylinder", "parent": "body", "name": "Колесо", "values": ["radius": "33 cm"]])
        let id = try #require(outcome.result["id"]?.string)
        let added = try #require(store.graph.components[ComponentID(id)])
        #expect(added.parent == "body" && added.kind == "cylinder" && added.name == "Колесо")
        #expect(value(store, added.id, "radius") == .number(0.33))
        #expect(outcome.edits.count == 1 && outcome.edits.first?.key == nil)
    }

    @Test func badValueReturnsError() async throws {
        let (store, tools) = try project()
        let before = store.graph
        let wrong: [JSONValue] = [
            ["component": "body", "key": "sizeX", "value": "5 kg"],
            ["component": "nope", "key": "sizeX", "value": "1"],
            ["component": "body", "key": "mass", "value": "1"],
            ["component": "body", "key": "sizeX", "value": "-2 m"],
            ["component": "body", "key": "sizeX"],
        ]
        for arguments in wrong {
            let outcome = await call(tools, "set_parameter", arguments)
            #expect(outcome.result["error"]?.string?.isEmpty == false, "\(arguments)")
            #expect(outcome.edits.isEmpty)
        }
        #expect(await call(tools, "fly", [:]).result["error"] != nil)
        #expect(store.graph == before)
    }

    @Test func undoRevertsLast() async throws {
        let (store, tools) = try project()
        _ = await call(tools, "set_parameter", ["component": "body", "key": "sizeX", "value": "2 m"])
        _ = await call(tools, "set_parameter", ["component": "body", "key": "sizeY", "value": "1 m"])
        let first = await call(tools, "undo", [:])
        #expect(first.result["error"] == nil)
        #expect(value(store, "body", "sizeY") == .number(0.6) && value(store, "body", "sizeX") == .number(2))
        _ = await call(tools, "undo", [:])
        #expect(value(store, "body", "sizeX") == .number(1))
        #expect(await call(tools, "undo", [:]).result["error"] != nil)
    }

    @Test func getComponentAndExplain() async throws {
        let (_, tools) = try project()
        let component = await call(tools, "get_component", ["component": "body"])
        #expect(component.result["kind"] == "box" && component.result["name"] == "Кузов")
        guard case .array(let parameters)? = component.result["parameters"] else {
            Issue.record("no parameters in \(component.result)")
            return
        }
        #expect(parameters.contains { $0["key"] == "sizeX" && $0["value"]?.string?.isEmpty == false })
        let explained = await call(tools, "explain", ["component": "body", "key": "sizeX"])
        #expect(explained.result["error"] == nil && explained.result["allowed"]?.string?.isEmpty == false)
    }

    /// A preset with no parent goes into the tunnel, as the window's menu does; a wrong parent is an error to read.
    @Test func presetGoesIntoTheTunnelByDefault() async throws {
        var registry = ShapeKinds.registry
        try registry.register(ComponentSpec(kind: "wind_tunnel", names: [.en: "Tunnel"]))
        let store = ProjectStore(registry: registry)
        try store.apply(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "T")), origin: .user)
        let tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
        let loaded = await call(tools, "load_preset", ["preset": "naca2412"])
        let root = ComponentID(try #require(loaded.result["root"]?.string))
        #expect(store.graph.components[root]?.parent == "tunnel")
        let wrong = await call(tools, "load_preset", ["preset": "naca2412", "parent": "nowhere"])
        #expect(wrong.result["error"]?.string?.contains("nowhere") == true)
    }

    @Test func presetAndReplace() async throws {
        let (store, tools) = try project()
        let loaded = await call(tools, "load_preset", ["preset": "ahmed25"])
        let root = try #require(loaded.result["root"]?.string)
        #expect(store.graph.components[ComponentID(root)] != nil)
        let replaced = await call(tools, "replace_component", ["component": "body", "kind": "sphere"])
        #expect(replaced.result["error"] == nil)
        #expect(store.graph.components["body"]?.kind == "sphere" && store.graph.components["body"]?.name == "Кузов")
    }
}
