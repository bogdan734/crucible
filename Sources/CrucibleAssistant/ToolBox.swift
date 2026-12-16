import CrucibleAudio
import CrucibleCAD
import CrucibleCore
import CrucibleEngine
import CrucibleGeometry
import CrucibleRocket
import Foundation

/// How many of the tools a model is offered: all of them; the core that builds and edits a model, measures it and runs the wind tunnel;
/// or the nine that find, set, add, build, edit and look. The core suits a model with a small window or a free tier that cannot take
/// thousands of tokens of tools in every request, the nine one that takes 4 000 (about 16 000 characters with the prompt).
public enum ToolProfile: String, Sendable, CaseIterable {
    case all, core, mini

    /// The tools of the nine.
    static let miniNames: Set<String> = [
        "find_parameters", "get_component", "set_parameter", "add_component", "build", "edit", "scene", "explain", "undo",
    ]
}

/// A change one tool call made to the model, with the command that undoes it.
public struct Edit: Sendable, Equatable, Identifiable {
    public let id = UUID()
    public let component: ComponentID
    /// The parameter that was set; nil when a component was added, replaced or loaded.
    public let key: ParamKey?
    public let before: ParamValue?
    public let after: ParamValue?
    public let inverse: Command
    /// What the chip says when one call changed many things at once, as `build` does; nil for a single change.
    public let note: String?
}

public struct ToolOutcome: Sendable, Equatable {
    public let result: JSONValue
    public let edits: [Edit]
}

/// The tools the assistant may call over one project. Changes go through the store with the turn as their origin;
/// a tool that cannot do what it was asked answers `{"error": …}`, so the model can try again.
@MainActor
public final class ToolBox {
    /// What a tool answers when it cannot go on.
    struct Failure: Error {
        let message: String
        init(_ message: String) { self.message = message }
    }

    struct Tool {
        let spec: ToolSpec
        let run: @MainActor (ToolBox, JSONValue, UUID) async throws -> JSONValue
    }

    public let store: ProjectStore
    let presets: [ShapePreset]
    /// The owner's parts; nil where there is none, as in some tests.
    let library: PartLibrary?
    let runner: Runner?
    /// Measures the shapes in the world; nil where there is no GPU at hand, as in some tests.
    let scene: SceneProbe?
    /// The edge of one cell of the flow grid in metres for a body with this box at this fidelity; nil when unknown.
    let cell: (@MainActor (AABB, Fidelity) -> Double?)?
    /// Builds the solids of CAD parts; nil where FreeCAD is not at hand, and then the CAD tools are not offered.
    let cad: CADPartBuilder?
    /// Plays an engine's note aloud; nil where there is no loudspeaker to play through, as in tests.
    let speaker: (any EngineSpeaker)?
    /// The language of names and values in what the tools answer.
    let lang: Lang
    /// Hears what the call under way is doing, for a call that takes a while: «Строю деталь 2 из 6: «Корпус»».
    public var onProgress: (@MainActor (String) -> Void)?
    private var tools: [Tool] = []
    /// This box's edits that `undo` may still take back, newest last.
    private var history: [Edit] = []
    /// Edits of the call under way.
    private var made: [Edit] = []

    public init(
        store: ProjectStore, presets: [ShapePreset], library: PartLibrary?, runner: Runner?,
        scene: SceneProbe? = nil, cell: (@MainActor (AABB, Fidelity) -> Double?)? = nil, cad: CADPartBuilder? = nil, lang: Lang = .ru,
        speaker: (any EngineSpeaker)? = nil, profile: ToolProfile = .all
    ) {
        self.store = store
        self.presets = presets
        self.library = library
        self.runner = runner
        self.scene = scene
        self.cell = cell
        // The smaller sets are offered without CAD, in the tools and in what the prompt and the edit verbs say of it.
        self.cad = profile == .all ? cad : nil
        self.lang = lang
        self.speaker = speaker
        let core = Self.modelTools + Self.buildTools + Self.editTools + Self.shapeTools + Self.sceneTools + Self.runTools
        tools = profile == .mini ? core.filter { ToolProfile.miniNames.contains($0.spec.name) } : profile == .core ? core : core + Self.engineTools
            + Self.rocketTools + Self.worldTools + Self.chemTools + Self.materialTools + Self.vehicleTools + [Self.tankTestTool, Self.gasFlowTool, Self.airMoverTool, Self.droneFlyTool] + Self.circuitTools
            + (cad == nil ? [] : Self.cadTools)
    }

    public var specs: [ToolSpec] {
        tools.map { tool in
            let spec = tool.spec
            return ToolSpec(name: spec.name, description: spec.description, parameters: spec.parameters, strictParameters: strict(spec.parameters))
        }
    }

    /// The schema with the names this project really has written in as enums: component ids, parameter keys, kinds,
    /// presets, fidelities. nil when the tool takes none of them.
    private func strict(_ schema: JSONValue) -> JSONValue? {
        guard case .object(var members) = schema, case .object(var properties)? = members["properties"] else { return nil }
        var changed = false
        for (argument, property) in properties {
            guard case .object(var member) = property, member["type"]?.string == "string", let names = names(for: argument) else { continue }
            member["enum"] = .array(names.map { .string($0) })
            properties[argument] = .object(member)
            changed = true
        }
        guard changed else { return nil }
        members["properties"] = .object(properties)
        return .object(members)
    }

    private func names(for argument: String) -> [String]? {
        let names: [String]
        switch argument {
        case "component", "parent", "target", "engine", "rocket", "site", "substance":
            names = store.graph.components.keys.map(\.raw).sorted()
        case "key":
            let specs = store.graph.components.values.flatMap { component in
                (store.registry.spec(component.kind)?.parameters ?? []) + component.custom.compactMap(\.spec)
            }
            names = Set(specs.map(\.key.raw)).sorted()
        case "kind":
            names = store.registry.all.map(\.kind)
        case "preset":
            names = presets.map(\.id) + EnginePresets.all.map(\.id) + RocketPresets.all.map(\.id)
        case "fidelity":
            names = ["look", "work", "fine", "reference"]
        default:
            return nil
        }
        return names.isEmpty ? nil : names
    }

    func report(_ text: String) { onProgress?(text) }

    /// Says which of `count` parts is being built; one part alone is named without a count.
    func reportBuilding(_ name: String, number: Int, of count: Int) {
        report(count == 1 ? "Строю деталь «\(name)»" : "Строю деталь \(number) из \(count): «\(name)»")
    }

    public func call(_ call: ToolCall, turn: UUID) async -> ToolOutcome {
        made = []
        // A call written as broken JSON arrives as its text under `INVALID_JSON`; telling the model some argument is
        // missing sent it hunting for the wrong fault.
        if call.arguments["INVALID_JSON"] != nil {
            let fault = "the call is not valid JSON (every bracket must close); send it again as one complete JSON object"
            return ToolOutcome(result: ["error": .string(fault)], edits: [])
        }
        guard let tool = tools.first(where: { $0.spec.name == call.name }) else {
            return ToolOutcome(result: ["error": .string("no tool \(call.name)")], edits: [])
        }
        do {
            let result = try await tool.run(self, call.arguments, turn)
            return ToolOutcome(result: result, edits: made)
        } catch let failure as Failure {
            return ToolOutcome(result: ["error": .string(failure.message)], edits: made)
        } catch {
            return ToolOutcome(result: ["error": .string("\(error)")], edits: made)
        }
    }

    /// Applies one command for the assistant. `key` is the parameter it sets, if any; `undoable` false for `undo`
    /// itself, so that a second `undo` reaches further back.
    @discardableResult
    func apply(_ command: Command, turn: UUID, component: ComponentID, key: ParamKey? = nil, note: String? = nil, undoable: Bool = true)
        throws -> [Warning]
    {
        let before = key.flatMap { store.graph.value(of: component, key: $0, registry: store.registry) }
        do {
            let inverse = try store.graph.applying(command, registry: store.registry).inverse
            let warnings = try store.apply(command, origin: .assistant(turn: turn))
            let after = key.flatMap { store.graph.value(of: component, key: $0, registry: store.registry) }
            let edit = Edit(component: component, key: key, before: before, after: after, inverse: inverse, note: note)
            made.append(edit)
            if undoable { history.append(edit) }
            return warnings
        } catch {
            throw Failure(describe(error))
        }
    }

    /// Takes back one edit for the person, wherever it stands in the list; `undo` no longer reaches it.
    public func revert(_ edit: Edit) throws(ModelError) {
        try store.apply(edit.inverse, origin: .user)
        history.removeAll { $0.id == edit.id }
    }

    /// Takes back the latest edit `undo` may still reach; nil when there is none.
    func undoLatest(turn: UUID) throws -> Edit? {
        guard let edit = history.last else { return nil }
        try apply(edit.inverse, turn: turn, component: edit.component, key: edit.key, undoable: false)
        history.removeLast()
        return edit
    }

    // MARK: Reading the model

    func component(_ arguments: JSONValue, _ name: String = "component") throws -> Component {
        let id = try string(arguments, name)
        guard let component = store.graph.components[ComponentID(id)] else {
            let ids = store.graph.components.keys.sorted().map(\.raw).joined(separator: ", ")
            throw Failure("no component \(id); there are: \(ids)")
        }
        return component
    }

    /// The component whose id, name or kind name holds every word of `query`, a word being matched by its first letters
    /// so that «бруска» finds «Брусок»; nil when none does or several do.
    func component(named query: String) -> Component? {
        func fold(_ text: String) -> String { text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil) }
        let words = fold(query).split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 3 }
        guard !words.isEmpty else { return nil }
        let matches = store.graph.components.values.filter { component in
            let names = store.registry.spec(component.kind).map { Array($0.names.values) } ?? []
            let haystack = fold(([component.id.raw, component.name, component.kind] + names).joined(separator: " "))
            return words.allSatisfy { haystack.contains($0.prefix(max(4, $0.count - 2))) }
        }
        return matches.count == 1 ? matches[0] : nil
    }

    func parameter(_ key: String, of component: Component) throws -> ParameterSpec {
        guard let parameter = store.graph.parameter(named: key, of: component, registry: store.registry) else {
            throw Failure("\(component.id.raw) has no parameter \(key); it has: \(keys(of: component))")
        }
        return parameter
    }

    /// The parameter a key names and what to multiply the written number by: a diameter is read as the radius it doubles,
    /// since requests give sizes of round parts in diameters and the parameters are radii.
    func parameter(reading key: String, of component: Component) throws -> (parameter: ParameterSpec, scale: Double) {
        let radius = key.replacingOccurrences(of: "diameter", with: "radius").replacingOccurrences(of: "Diameter", with: "Radius")
        if radius != key, store.graph.parameter(named: key, of: component, registry: store.registry) == nil,
            let found = store.graph.parameter(named: radius, of: component, registry: store.registry)
        {
            return (found, 0.5)
        }
        return (try parameter(key, of: component), 1)
    }

    func keys(of component: Component) -> String {
        guard let spec = store.registry.spec(component.kind) else { return "" }
        return (spec.parameters + component.custom.compactMap(\.spec)).map(\.key.raw).joined(separator: ", ")
    }

    func string(_ arguments: JSONValue, _ name: String) throws -> String {
        guard let value = arguments[name]?.string, !value.isEmpty else { throw Failure("\(name) is required") }
        return value
    }

    func name(of parameter: ParameterSpec) -> String {
        parameter.names[lang]?.first ?? parameter.names[.en]?.first ?? parameter.key.raw
    }

    func name(of spec: ComponentSpec) -> String { spec.names[lang] ?? spec.names[.en] ?? spec.kind }

    /// A value as the model reads it: numbers in the parameter's display unit.
    func text(_ value: ParamValue, of parameter: ParameterSpec) -> String {
        switch (value, parameter.domain) {
        case let (.number(v), .number(dimension, display, _, _)):
            UnitFormatter(lang: lang).string(Quantity(si: v, dimension: dimension), in: display, digits: 4)
        case let (.number(v), _): String(v)
        case let (.integer(v), _): String(v)
        case let (.choice(id), _): id
        case let (.flag(on), _): on ? "on" : "off"
        case let (.points(points), _): "sketch of \(points.count) points"
        case let (.text(words), _): words
        }
    }

    func range(_ range: ClosedRange<Double>, of parameter: ParameterSpec) -> String {
        guard case let .number(dimension, display, _, _) = parameter.domain else { return "\(range)" }
        let formatter = UnitFormatter(lang: lang)
        return formatter.value(Quantity(si: range.lowerBound, dimension: dimension), in: display, digits: 4) + "…"
            + formatter.string(Quantity(si: range.upperBound, dimension: dimension), in: display, digits: 4)
    }

    /// Typed text as a value of the parameter, or why it is none.
    func value(_ text: String, for parameter: ParameterSpec) throws -> ParamValue {
        do {
            return try parameter.domain.value(from: text)
        } catch {
            throw Failure(describe(error, parameter))
        }
    }

    private func describe(_ error: InputError, _ parameter: ParameterSpec) -> String {
        switch error {
        case .unit(.empty): "the value is empty"
        case .unit(.invalidNumber(let text)): "not a number: \(text)"
        case .unit(.missingUnit): "give a unit"
        case .unit(.unknownUnit(let unit)): "unknown unit \(unit)"
        case .unit(.dimensionMismatch): "that unit does not fit \(parameter.key.raw)"
        case .notAnInteger(let text): "\(text) is not a whole number"
        case .unknownChoice(let text):
            if case .choice(let options) = parameter.domain {
                "\(text) is not an option; options: \(options.map(\.id).joined(separator: ", "))"
            } else {
                "\(text) is not an option"
            }
        case .notAFlag(let text): "\(text) is not on or off"
        case .notTyped: "\(parameter.key.raw) is not set by text"
        }
    }

    func describe(_ error: ModelError) -> String {
        switch error {
        case let .outOfRange(component, key, allowed):
            let parameter = store.graph.components[component].flatMap { store.graph.parameter(key, of: $0, registry: store.registry) }
            return "\(key.raw) must be within " + (parameter.map { range(allowed, of: $0) } ?? "\(allowed)")
        case let .outOfIntegerRange(_, key, allowed):
            return "\(key.raw) must be a whole number from \(allowed.lowerBound) to \(allowed.upperBound)"
        case let .unknownChoice(_, key, options):
            return "\(key.raw) must be one of: \(options.joined(separator: ", "))"
        case let .pointCount(_, key, allowed):
            return "the sketch \(key.raw) needs \(allowed.lowerBound) to \(allowed.upperBound) points"
        case let .typeMismatch(_, key):
            return "\(key.raw) cannot take that kind of value"
        case let .unknownParameter(component, key):
            return "\(component.raw) has no parameter \(key.raw)"
        case let .unknownComponent(id):
            return "no component \(id.raw)"
        case let .unknownParent(id):
            return "no parent \(id.raw)"
        case let .duplicateComponent(id):
            return "\(id.raw) exists already"
        case let .duplicateParameter(component, key):
            return "\(component.raw) has \(key.raw) already"
        case let .invalidParameterKey(key):
            return "\(key.raw) is not a name: letters, digits and _, starting with a letter"
        case .cyclicParent:
            return "a part cannot go inside itself or what is inside it"
        case let .formula(component, key, problem):
            return "the formula of \(component.raw).\(key.raw) " + describe(problem)
        default:
            return "\(error)"
        }
    }

    private func describe(_ error: FormulaError) -> String {
        switch error {
        case .syntax(let rest): rest.isEmpty ? "ends too early" : "cannot be read near \(rest)"
        case .arguments(let function): "gives \(function) the wrong number of arguments"
        case .unknownName(let name): "names \(name), which is no parameter here"
        case .unknownFunction(let name): "calls \(name), which is no function"
        case .notANumber(let name): "uses \(name), which is not a number"
        case .dimensionMismatch: "comes out in the wrong unit"
        case .notFinite: "divides by zero or takes a root of a negative number"
        case .cycle(let names): "goes round in a circle: \(names.joined(separator: " -> "))"
        }
    }
}
