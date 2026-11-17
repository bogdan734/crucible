import CrucibleCore
import CrucibleEngine
import CrucibleGeometry
import CrucibleRocket
import Foundation

/// Tools that read the model and change its parameters and components.
extension ToolBox {
    static var modelTools: [Tool] {
        [findParameters, getComponent, setParameter, addComponent, replaceComponent, loadPreset, explain, undo]
    }

    /// A JSON Schema object with string members; the ones in `required` must be given.
    static func schema(_ members: [String: String], required: [String], extra: [String: JSONValue] = [:]) -> JSONValue {
        var properties: [String: JSONValue] = [:]
        for (name, description) in members { properties[name] = ["type": "string", "description": .string(description)] }
        for (name, value) in extra { properties[name] = value }
        return ["type": "object", "properties": .object(properties), "required": .array(required.map { .string($0) })]
    }

    private static let findParameters = Tool(
        spec: ToolSpec(
            name: "find_parameters",
            description: "Find parameters of the project's components by words in Russian, Ukrainian or English. "
                + "Returns the best matches with component, key, name and current value.",
            parameters: schema(["query": "words naming the parameter, e.g. 'wheel radius'"], required: ["query"]))
    ) { box, arguments, _ in
        let query = try box.string(arguments, "query")
        let found = ParameterIndex(registry: box.store.registry, graph: box.store.graph).search(query, limit: 8)
        var hits = found.map { (component: $0.component, key: $0.key) }
        var note: JSONValue = .null
        // Words that name a component and no parameter of it ("block", "тоннель"): the parameters of that component
        // are the answer. Models that got an empty list asked again and again with longer and longer queries.
        if hits.isEmpty, let component = box.component(named: query) {
            hits = (box.store.registry.spec(component.kind)?.parameters ?? []).prefix(12).map { (component.id, $0.key) }
            note = .string("no parameter matches the words; these are the parameters of \(component.id.raw), which they name")
        }
        var answer: [String: JSONValue] = ["hits": .array(hits.compactMap { hit -> JSONValue? in
            guard let component = box.store.graph.components[hit.component],
                let parameter = box.store.graph.parameter(hit.key, of: component, registry: box.store.registry),
                let value = box.store.graph.value(of: hit.component, key: hit.key, registry: box.store.registry)
            else { return nil }
            return [
                "component": .string(component.id.raw), "componentName": .string(component.name),
                "key": .string(hit.key.raw), "name": .string(box.name(of: parameter)),
                "value": .string(box.text(value, of: parameter)),
            ]
        })]
        if note != .null { answer["note"] = note }
        return .object(answer)
    }

    private static let getComponent = Tool(
        spec: ToolSpec(
            name: "get_component",
            description: "A component's kind, name, parent, children and every parameter with its current value.",
            parameters: schema(["component": "component id"], required: ["component"]))
    ) { box, arguments, _ in
        let component = try box.component(arguments)
        let graph = box.store.graph
        let children = graph.components.values.filter { $0.parent == component.id }.map(\.id.raw).sorted()
        let spec = box.store.registry.spec(component.kind)
        let parameters = ((spec?.parameters ?? []) + component.custom.compactMap(\.spec)).compactMap { parameter -> JSONValue? in
            guard let value = graph.value(of: component.id, key: parameter.key, registry: box.store.registry) else { return nil }
            var row: [String: JSONValue] = [
                "key": .string(parameter.key.raw), "name": .string(box.name(of: parameter)),
                "value": .string(box.text(value, of: parameter)),
            ]
            if let formula = component.formulas[parameter.key] { row["formula"] = .string(formula.text) }
            return .object(row)
        }
        return [
            "id": .string(component.id.raw), "kind": .string(component.kind),
            "kindName": .string(spec.map { box.name(of: $0) } ?? component.kind), "name": .string(component.name),
            "parent": component.parent.map { .string($0.raw) } ?? .null,
            "children": .array(children.map { .string($0) }), "parameters": .array(parameters),
        ]
    }

    private static let setParameter = Tool(
        spec: ToolSpec(
            name: "set_parameter",
            description: "Set one parameter. The value is text with or without a unit ('450 cm', '30 deg', '120 km/h'), "
                + "an option by name, a whole number, on/off, or words as they are written ('' clears them). Formulas go through set_formula.",
            parameters: schema(
                ["component": "component id", "key": "parameter key", "value": "the new value as text"],
                required: ["component", "key", "value"]))
    ) { box, arguments, turn in
        let component = try box.component(arguments)
        let parameter = try box.parameter(try box.string(arguments, "key"), of: component)
        // Words may be cleared; every other value must be given.
        let text: String
        if case .words = parameter.domain, let given = arguments["value"]?.string { text = given } else { text = try box.string(arguments, "value") }
        guard !text.hasPrefix("=") else { throw Failure("a formula goes through set_formula") }
        let value = try box.value(text, for: parameter)
        let warnings = try box.apply(
            .set(component.id, parameter.key, value), turn: turn, component: component.id, key: parameter.key)
        var result: [String: JSONValue] = ["value": .string(box.text(value, of: parameter))]
        if let warning = warnings.first { result["warning"] = .string("unusual; typically \(box.range(warning.typical, of: parameter))") }
        return .object(result)
    }

    private static let addComponent = Tool(
        spec: ToolSpec(
            name: "add_component",
            description: "Add a component of a kind, optionally under a parent and with some parameters set "
                + "(values as text, as for set_parameter). Returns the new id.",
            parameters: schema(
                ["kind": "component kind", "parent": "parent component id", "name": "display name"], required: ["kind"],
                extra: ["values": ["type": "object", "description": "parameter key → value text"]]))
    ) { box, arguments, turn in
        let kind = try box.string(arguments, "kind")
        guard let spec = box.store.registry.spec(kind) else {
            throw Failure("no kind \(kind); kinds: \(box.store.registry.all.map(\.kind).joined(separator: ", "))")
        }
        let parent = arguments["parent"]?.string.map { ComponentID($0) }
        if let parent, box.store.graph.components[parent] == nil { throw Failure("no component \(parent.raw)") }
        // A shape lands where the window would put it: inside a shape, else in the tunnel above the road.
        var component: Component
        if ShapeKinds.isShape(kind), case .add(let placed) = ShapePlacement.addition(kind: kind, into: parent, graph: box.store.graph).command {
            component = placed
        } else {
            component = Component(id: box.store.graph.freshID(prefix: kind), kind: kind, name: box.name(of: spec), parent: parent)
        }
        let id = component.id
        if let name = arguments["name"]?.string { component.name = name }
        if case .object(let values)? = arguments["values"] {
            for (key, text) in values {
                let parameter = try box.parameter(key, of: component)
                guard let text = text.string else { throw Failure("the value of \(key) must be text") }
                component.values[parameter.key] = try box.value(text, for: parameter)
            }
        }
        try box.apply(.add(component), turn: turn, component: id)
        return ["id": .string(id.raw)]
    }

    private static let replaceComponent = Tool(
        spec: ToolSpec(
            name: "replace_component",
            description: "Replace a component with one of another kind at its defaults; id, name, parent and children stay.",
            parameters: schema(["component": "component id", "kind": "the new kind"], required: ["component", "kind"]))
    ) { box, arguments, turn in
        let old = try box.component(arguments)
        let kind = try box.string(arguments, "kind")
        guard box.store.registry.spec(kind) != nil else { throw Failure("no kind \(kind)") }
        let new = Component(id: old.id, kind: kind, name: old.name, parent: old.parent)
        try box.apply(.replace(old.id, with: new), turn: turn, component: old.id)
        return ["id": .string(old.id.raw)]
    }

    private static let loadPreset = Tool(
        spec: ToolSpec(
            name: "load_preset",
            description: "Add a ready-made model by preset id, optionally under a parent. Presets: "
                + ShapePresets.all.map { "\($0.id) (\($0.title))" }.joined(separator: ", ") + ". Engines, added at the top of the project: "
                + EnginePresets.all.map { "\($0.id) (\($0.title))" }.joined(separator: ", ") + ". Rockets, at the top of the project: "
                + RocketPresets.all.map { "\($0.id) (\($0.title))" }.joined(separator: ", ") + ".",
            parameters: schema(["preset": "preset id", "parent": "parent component id"], required: ["preset"]))
    ) { box, arguments, turn in
        let id = try box.string(arguments, "preset")
        if let engine = EnginePresets.all.first(where: { $0.id == id }) {
            let parent = try arguments["parent"]?.string.map { _ in try box.component(arguments, "parent").id }
            let root = box.store.graph.freshIDs(prefixes: ["engine"])[0]
            try box.apply(.add(engine.component(id: root, parent: parent)), turn: turn, component: root)
            return ["root": .string(root.raw), "source": .string(engine.source)]
        }
        if let rocket = RocketPresets.all.first(where: { $0.id == id }) {
            let parent = try arguments["parent"]?.string.map { _ in try box.component(arguments, "parent").id }
            let root = box.store.graph.freshIDs(prefixes: ["rocket"])[0]
            try box.apply(.add(rocket.component(id: root, parent: parent)), turn: turn, component: root)
            return ["root": .string(root.raw), "source": .string(rocket.source)]
        }
        guard let preset = box.presets.first(where: { $0.id == id }) else {
            throw Failure("no preset \(id); presets: \((box.presets.map(\.id) + EnginePresets.all.map(\.id) + RocketPresets.all.map(\.id)).joined(separator: ", "))")
        }
        // Without a parent a preset goes where the window's menu puts it, into the tunnel; at the top of the project
        // nothing would blow over it, and the models that left the parent out said it was in the tunnel.
        let parent = try arguments["parent"]?.string.map { _ in try box.component(arguments, "parent").id } ?? ShapePlacement.tunnel(in: box.store.graph)
        let (command, root) = preset.make(parent, box.store.graph)
        try box.apply(command, turn: turn, component: root)
        return ["root": .string(root.raw), "source": .string(preset.source)]
    }

    private static let explain = Tool(
        spec: ToolSpec(
            name: "explain",
            description: "What a parameter means, where its numbers come from, and its usual and allowed range.",
            parameters: schema(["component": "component id", "key": "parameter key"], required: ["component", "key"]))
    ) { box, arguments, _ in
        let component = try box.component(arguments)
        let parameter = try box.parameter(try box.string(arguments, "key"), of: component)
        var result: [String: JSONValue] = [
            "name": .string(box.name(of: parameter)),
            "doc": .string(parameter.doc[box.lang] ?? parameter.doc[.ru] ?? parameter.doc[.en] ?? ""),
            "source": .string(parameter.source ?? "not given"),
        ]
        switch parameter.domain {
        case let .number(_, _, hard, typical):
            result["typical"] = .string(box.range(typical, of: parameter))
            result["allowed"] = .string(box.range(hard, of: parameter))
        case let .integer(range):
            result["allowed"] = .string("\(range.lowerBound)…\(range.upperBound)")
        case let .choice(options):
            result["options"] = .array(options.map { .string($0.id) })
        case .flag, .profile, .text, .words:
            break
        }
        return .object(result)
    }

    private static let undo = Tool(
        spec: ToolSpec(
            name: "undo",
            description: "Take back the latest change the assistant made that is not taken back yet.",
            parameters: schema([:], required: []))
    ) { box, _, turn in
        guard let edit = try box.undoLatest(turn: turn) else { throw Failure("nothing of the assistant's to take back") }
        return ["undone": .string(edit.key.map { "\(edit.component.raw).\($0.raw)" } ?? edit.component.raw)]
    }
}
