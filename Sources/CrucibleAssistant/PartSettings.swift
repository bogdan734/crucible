import CrucibleCore
import Foundation

/// What a call says about one part: a name, values and sketches, own numbers, formulas. `build` reads it for a part it
/// makes and `edit` for a part that exists, so what a model learns from one holds for the other.
@MainActor
struct PartSettings {
    typealias Failure = ToolBox.Failure

    var name: String?
    /// Values and sketches by key, in SI.
    var values: [ParamKey: ParamValue] = [:]
    var parameters: [(path: String, parameter: CustomParameter)] = []
    /// A formula's key stays text until the part has its own numbers, which the key may name. Empty text frees the number.
    var formulas: [(path: String, key: String, text: String)] = []

    var isEmpty: Bool { name == nil && values.isEmpty && parameters.isEmpty && formulas.isEmpty }

    /// What this changes, as the tools tell it: keys, own numbers and "name".
    var changed: [String] {
        let all = values.keys.map(\.raw).sorted() + parameters.map(\.parameter.key.raw) + formulas.map(\.key) + (name == nil ? [] : ["name"])
        return all.reduce(into: []) { if !$0.contains($1) { $0.append($1) } }
    }

    /// Reads the members of `given` for `component`. `allowed` are the members the caller reads itself; `hint` ends the
    /// message about any member that is neither those nor a member of every part.
    init(_ given: [String: JSONValue], path: String, of component: Component, allowed: Set<String>, hint: String, box: ToolBox) throws {
        let registry = box.store.registry
        let sketches = (registry.spec(component.kind)?.parameters ?? []).filter { if case .profile = $0.domain { true } else { false } }
        let members = allowed.union(["name", "values", "formulas", "parameters"])
        var entries: [String: JSONValue] = [:]
        if let given = given["values"] {
            guard case .object(let object) = given else { throw Failure("\(path).values must be an object {key: value}") }
            entries = object
        }
        for member in given.keys.sorted() where !members.contains(member) && !sketches.contains(where: { $0.key.raw == member }) {
            // A parameter written beside the values instead of inside them is meant as a value; anything else is no member.
            guard (try? box.parameter(reading: member, of: component)) != nil else {
                let all = (members.sorted() + sketches.map(\.key.raw)).joined(separator: ", ")
                throw Failure("\(path).\(member) is no member of a part; the members are \(all)\(hint)")
            }
            guard entries[member] == nil else { throw Failure("\(path).\(member) is given twice, beside values and inside it") }
            entries[member] = given[member]
        }
        if let given = given["name"] {
            guard let text = given.string, !text.isEmpty else { throw Failure("\(path).name must be text") }
            name = text
        }
        for key in entries.keys.sorted() {
            let here = "\(path).values.\(key)"
            let (parameter, scale) = try ToolBox.tagged(here) { try box.parameter(reading: key, of: component) }
            let text = try ToolBox.tagged(here) { try Self.text(of: entries[key] ?? .null) }
            var value = try ToolBox.tagged(here) { try box.value(text, for: parameter) }
            if scale != 1, case .number(let number) = value { value = .number(number * scale) }
            guard values[parameter.key] == nil else { throw Failure("\(here): \(parameter.key.raw) is given twice") }
            values[parameter.key] = value
        }
        for sketch in sketches {
            guard let drawing = given[sketch.key.raw] else { continue }
            values[sketch.key] = .points(try ToolBox.tagged("\(path).\(sketch.key.raw)") { try box.points(from: drawing) })
        }
        if let given = given["parameters"] {
            guard case .array(let items) = given else { throw Failure("\(path).parameters must be a list of {name, unit, value}") }
            for (index, item) in items.enumerated() {
                let here = "\(path).parameters[\(index)]"
                let parameter = try ToolBox.tagged(here) {
                    try box.customParameter(
                        name: try box.string(item, "name"), unit: try box.string(item, "unit"), value: try Self.text(of: item["value"] ?? .null))
                }
                parameters.append((here, parameter))
            }
        }
        if let given = given["formulas"] {
            guard case .object(let entries) = given else { throw Failure("\(path).formulas must be an object {key: formula}") }
            for key in entries.keys.sorted() {
                guard let text = entries[key]?.string else { throw Failure("\(path).formulas.\(key) must be text") }
                formulas.append(("\(path).formulas.\(key)", key, text))
            }
        }
    }

    /// A value as the text `ToolBox.value(_:for:)` reads: text as it is, a bare number in the parameter's usual unit.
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

extension ToolBox {
    /// Runs `body`; a failure it throws says where in the call it happened before it says what.
    static func tagged<T>(_ path: String, _ body: () throws -> T) throws -> T {
        do {
            return try body()
        } catch let failure as Failure {
            throw Failure("\(path): \(failure.message)")
        }
    }

    /// The graph after `command`; a failure names the place in the call that caused it.
    func applying(_ command: Command, to graph: ModelGraph, path: String) throws -> ModelGraph {
        do {
            return try graph.applying(command, registry: store.registry).graph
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
            throw Failure("\(place): \(describe(error))")
        }
    }

    /// An id a formula can name: ASCII letters and digits, the rest turned into `_`; empty when nothing is left.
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
}
