/// The model of a project: components and the links between their ports.
public struct ModelGraph: Codable, Sendable, Equatable {
    public internal(set) var components: [ComponentID: Component] = [:]
    /// Sorted, so the saved file does not depend on insertion order.
    public internal(set) var connections: [Connection] = []

    public init() {}

    /// The first unused id of the form `prefix1`, `prefix2`, ...
    public func freshID(prefix: String) -> ComponentID {
        var number = 1
        while components[ComponentID("\(prefix)\(number)")] != nil { number += 1 }
        return ComponentID("\(prefix)\(number)")
    }

    /// `base` when it is free, else `base_2`, `base_3`, … Ids in `avoiding` count as taken.
    public func uniqueID(_ base: String, avoiding extra: Set<ComponentID> = []) -> ComponentID {
        var id = ComponentID(base)
        var number = 2
        while components[id] != nil || extra.contains(id) {
            id = ComponentID("\(base)_\(number)")
            number += 1
        }
        return id
    }

    /// A name as an id a formula can use: ASCII letters and digits, anything else turned into `_`; empty when nothing is left.
    public static func slug(_ text: String) -> String {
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

    /// Unused ids for several new components at once, distinct from each other: `box1`, `wheel1`, `wheel2`, ...
    public func freshIDs(prefixes: [String]) -> [ComponentID] {
        var taken = Set(components.keys)
        return prefixes.map { prefix in
            var number = 1
            while taken.contains(ComponentID("\(prefix)\(number)")) { number += 1 }
            let id = ComponentID("\(prefix)\(number)")
            taken.insert(id)
            return id
        }
    }

    /// The formula's result, else the stored value, else the spec default. Nil for an unknown key, and for a formula
    /// that does not evaluate: `applying` never leaves one behind, `checkFormulas` names it in a file read from disk.
    public func value(of id: ComponentID, key: ParamKey, registry: ComponentRegistry) -> ParamValue? {
        guard let component = components[id] else { return nil }
        if component.formulas[key] != nil {
            guard let result = try? quantity(of: id, key: key, registry: registry, path: []) else { return nil }
            return .number(result.si)
        }
        return component.values[key] ?? parameter(key, of: component, registry: registry)?.defaultValue
    }

    /// The component `id` turned into another kind: values whose key exists in the new kind and still fit are kept.
    public func converting(
        _ id: ComponentID, toKind kind: String, registry: ComponentRegistry
    ) throws(ModelError) -> Component {
        guard let old = components[id] else { throw .unknownComponent(id) }
        guard let spec = registry.spec(kind) else { throw .unknownKind(kind) }
        var values: [ParamKey: ParamValue] = [:]
        for (key, value) in old.values {
            guard let parameter = spec.parameter(key) ?? old.custom.first(where: { $0.key == key })?.spec else { continue }
            switch parameter.domain.check(value) {
            case .ok, .outsideTypical: values[key] = value
            case .outOfRange, .outOfIntegerRange, .unknownChoice, .pointCount, .typeMismatch: break
            }
        }
        let formulas = old.formulas.filter { values[$0.key] != nil }
        return Component(
            id: id, kind: kind, name: old.name, parent: old.parent, values: values, formulas: formulas, custom: old.custom)
    }

    /// `root` and everything below it, parents before children.
    public func subtree(of root: ComponentID) -> [ComponentID] {
        var order = [root]
        var next = 0
        while next < order.count {
            let current = order[next]
            next += 1
            order += components.values.filter { $0.parent == current }.map(\.id).sorted()
        }
        return order
    }
}
