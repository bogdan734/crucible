import CrucibleCore
import CrucibleGeometry
import Foundation

/// The tool that makes models from scratch: a whole tree of parts in one call.
extension ToolBox {
    static var buildTools: [Tool] { [buildTool] }

    /// Parts one call may make; more would flood the answer.
    static let maxBuiltParts = 100

    private static let buildTool = Tool(
        spec: ToolSpec(
            name: "build",
            description: "Make parts in one call, all or nothing, with one undo. parts is a list of {kind, id?, name?, values?, "
                + "formulas?, parameters?, profile?, children?}. id: a short slug other parts may name in formulas; name: what "
                + "the part is, in the user's words. values: parameter key → text with a unit ('70 cm') or a bare number in "
                + "the usual unit (metres, degrees). x, y, z put the part's centre in its parent: z is up and the floor is "
                + "z = 0, so a body that stands on the floor has z = half its height. children are shapes inside this one: "
                + "mode add joins them, mode cut makes a hole, mode intersect keeps the common part; they start at the "
                + "parent's centre. formulas: key → formula over other parameters ('sizeX * 0.4') or id.key of any part. "
                + "parameters: own numbers [{name, unit, value}] for formulas. profile: {points: [[x, y], …], unit?} for "
                + "extrude (outline), revolve (x radius, y height) and loft (profileTop for the top). The answer lists the "
                + "ids made, where they stand and what is wrong; check it, then correct with the other tools.",
            parameters: schema(
                ["parent": "shape to build inside; the wind tunnel when not given"], required: ["parts"],
                extra: ["parts": ["type": "array", "description": "the parts to make", "items": ["type": "object"]]]))
    ) { box, arguments, turn in
        let parent = try arguments["parent"]?.string.map { _ in try box.component(arguments, "parent").id }
            ?? ShapePlacement.tunnel(in: box.store.graph)
        guard case .array(let parts)? = arguments["parts"], !parts.isEmpty else {
            throw Failure("parts must be a list of {kind, …}; there is none")
        }
        var plan = BuildPlan(box: box)
        for (index, part) in parts.enumerated() { try plan.add(part, path: "parts[\(index)]", parent: parent) }
        try plan.finishFormulas()
        guard let first = plan.created.first else { throw Failure("parts must be a list of {kind, …}; there is none") }
        let note = "Собрано деталей: \(plan.created.count)"
        try box.apply(.batch(plan.commands), turn: turn, component: first.id, note: note)
        return await plan.answer()
    }
}

/// A build in progress: the model as it would stand after each command, so that a failure names the part that caused
/// it, and the commands that make it happen as one.
@MainActor
private struct BuildPlan {
    typealias Failure = ToolBox.Failure

    let box: ToolBox
    var working: ModelGraph
    var commands: [Command] = []
    var created: [(id: ComponentID, path: String)] = []
    /// Formulas wait until every part exists, so that they may name parts that come later.
    private var formulas: [(path: String, id: ComponentID, key: String, text: String)] = []

    init(box: ToolBox) {
        self.box = box
        working = box.store.graph
    }

    private static let members: Set<String> = ["id", "kind", "name", "values", "formulas", "parameters", "children"]

    mutating func add(_ part: JSONValue, path: String, parent: ComponentID?) throws {
        guard case .object(let given) = part else { throw Failure("\(path) must be an object like {\"kind\": \"box\", …}") }
        guard created.count < ToolBox.maxBuiltParts else {
            throw Failure("too many parts: build at most \(ToolBox.maxBuiltParts) in one call and the rest inside them with parent")
        }
        guard let kind = given["kind"]?.string, !kind.isEmpty else { throw Failure("\(path).kind is required") }
        guard let spec = box.store.registry.spec(kind) else {
            throw Failure("\(path).kind: no kind \(kind); shapes: \(ShapeKinds.all.map(\.kind).joined(separator: ", "))")
        }
        guard ShapeKinds.isShape(kind) else {
            throw Failure("\(path).kind: \(kind) is not a shape; build makes shapes: \(ShapeKinds.all.map(\.kind).joined(separator: ", "))")
        }

        let id = uniqueID(requested: given["id"]?.string, kind: kind)
        let sketches = spec.parameters.filter { if case .profile = $0.domain { true } else { false } }
        // A new shape starts where the window would put it: above the road at the top, at its parent's centre inside.
        guard case .add(let start) = ShapePlacement.addition(kind: kind, into: parent, graph: working).command else {
            preconditionFailure("a new shape is an addition")
        }
        let number = working.components.values.filter { $0.kind == kind }.count + 1
        var component = Component(
            id: id, kind: kind, name: given["name"]?.string ?? "\(box.name(of: spec)) \(number)", parent: start.parent, values: start.values)

        for member in given.keys.sorted() where !Self.members.contains(member) && !sketches.contains(where: { $0.key.raw == member }) {
            if box.store.graph.parameter(named: member, of: component, registry: box.store.registry) != nil {
                throw Failure("\(path).\(member) is a parameter: put it in values, as {\"values\": {\"\(member)\": …}}")
            }
            let allowed = Self.members.sorted() + sketches.map(\.key.raw)
            throw Failure("\(path).\(member) is no member of a part; the members are \(allowed.joined(separator: ", ")); parts inside go in children")
        }
        if let values = given["values"] {
            guard case .object(let entries) = values else { throw Failure("\(path).values must be an object {key: value}") }
            for key in entries.keys.sorted() {
                let here = "\(path).values.\(key)"
                let parameter = try tagged(here) { try box.parameter(key, of: component) }
                let text = try tagged(here) { try Self.text(of: entries[key] ?? .null) }
                component.values[parameter.key] = try tagged(here) { try box.value(text, for: parameter) }
            }
        }
        for sketch in sketches {
            guard let drawing = given[sketch.key.raw] else { continue }
            let points = try tagged("\(path).\(sketch.key.raw)") { try box.points(from: drawing) }
            component.values[sketch.key] = .points(points)
        }
        try run(.add(component), path: path)
        created.append((id, path))

        if let list = given["parameters"] {
            guard case .array(let items) = list else { throw Failure("\(path).parameters must be a list of {name, unit, value}") }
            for (index, item) in items.enumerated() {
                let here = "\(path).parameters[\(index)]"
                let parameter = try tagged(here) {
                    try box.customParameter(
                        name: try box.string(item, "name"), unit: try box.string(item, "unit"), value: try Self.text(of: item["value"] ?? .null))
                }
                try run(.addParameter(id, parameter), path: here)
            }
        }
        if let list = given["formulas"] {
            guard case .object(let entries) = list else { throw Failure("\(path).formulas must be an object {key: formula}") }
            for key in entries.keys.sorted() {
                guard let text = entries[key]?.string else { throw Failure("\(path).formulas.\(key) must be text") }
                formulas.append(("\(path).formulas.\(key)", id, key, text))
            }
        }
        if let list = given["children"] {
            guard case .array(let items) = list else { throw Failure("\(path).children must be a list of parts") }
            for (index, child) in items.enumerated() { try add(child, path: "\(path).children[\(index)]", parent: id) }
        }
    }

    mutating func finishFormulas() throws {
        for formula in formulas {
            guard let component = working.components[formula.id] else { continue }
            let parameter = try tagged(formula.path) { try box.parameter(formula.key, of: component) }
            try run(.setFormula(formula.id, parameter.key, Formula(formula.text)), path: formula.path)
        }
    }

    /// Where the parts stand and what is wrong with the model, when it can be measured.
    func answer() async -> JSONValue {
        var report: SceneReport?
        var warning: String?
        do {
            report = try await box.measuredScene()
        } catch let failure as Failure {
            warning = "built, but \(failure.message)"
        } catch {
            warning = "built, but could not measure: \(error)"
        }
        let rows = created.map { made -> JSONValue in
            var row = report?.partRow(made.id) ?? [:]
            if row.isEmpty, let component = box.store.graph.components[made.id] {
                row = ["id": .string(made.id.raw), "kind": .string(component.kind), "name": .string(component.name)]
                if let parent = component.parent { row["parent"] = .string(parent.raw) }
            }
            row["path"] = .string(made.path)
            return .object(row)
        }
        var answer: [String: JSONValue] = ["built": .number(Double(created.count)), "parts": .array(rows)]
        if let report { answer["problems"] = .array(report.problemList) }
        if let warning { answer["warning"] = .string(warning) }
        return .object(answer)
    }

    // MARK: Steps

    /// Applies the command to the model in progress; a failure names the place in the call that caused it.
    private mutating func run(_ command: Command, path: String) throws {
        do {
            working = try working.applying(command, registry: box.store.registry).graph
        } catch {
            var place = path
            switch error {
            case .outOfRange(_, let key, _), .outOfIntegerRange(_, let key, _), .unknownChoice(_, let key, _), .typeMismatch(_, let key),
                .unknownParameter(_, let key):
                place += ".values.\(key.raw)"
            case .pointCount(_, let key, _):
                place += ".\(key.raw)"
            default:
                break
            }
            throw Failure("\(place): \(box.describe(error))")
        }
        commands.append(command)
    }

    private func tagged<T>(_ path: String, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let failure as Failure {
            throw Failure("\(path): \(failure.message)")
        }
    }

    /// The id asked for as a slug that works in a formula, made unique; `box1`, `box2`… when none is asked for.
    private func uniqueID(requested: String?, kind: String) -> ComponentID {
        guard let requested, case let base = Self.slug(requested), !base.isEmpty else { return working.freshID(prefix: kind) }
        var id = ComponentID(base)
        var number = 2
        while working.components[id] != nil {
            id = ComponentID("\(base)_\(number)")
            number += 1
        }
        return id
    }

    static func slug(_ text: String) -> String {
        let latin = text.applyingTransform(.toLatin, reverse: false) ?? text
        let plain = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        var slug = ""
        for character in plain.lowercased() {
            if character.isASCII, character.isLetter || character.isNumber {
                slug.append(character)
            } else if !slug.isEmpty, slug.last != "_" {
                slug.append("_")
            }
        }
        while slug.hasSuffix("_") { slug.removeLast() }
        return slug.first?.isNumber == true ? "p" + slug : slug
    }

    /// A value as the text `value(_:for:)` reads: text as it is, a bare number in the parameter's usual unit.
    static func text(of value: JSONValue) throws -> String {
        switch value {
        case .string(let text): return text
        case .number(let number):
            var text = String(format: "%.9f", number)
            while text.hasSuffix("0") { text.removeLast() }
            return text.hasSuffix(".") ? String(text.dropLast()) : text
        case .bool(let on): return on ? "on" : "off"
        default: throw Failure("the value must be text or a number")
        }
    }
}
