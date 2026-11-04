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

    /// The stored value, or the spec default when the key was never set.
    public func value(of id: ComponentID, key: ParamKey, registry: ComponentRegistry) -> ParamValue? {
        guard let component = components[id] else { return nil }
        return component.values[key] ?? registry.spec(component.kind)?.parameter(key)?.defaultValue
    }

    /// The component `id` turned into another kind: values whose key exists in the new kind and still fit are kept.
    public func converting(
        _ id: ComponentID, toKind kind: String, registry: ComponentRegistry
    ) throws(ModelError) -> Component {
        guard let old = components[id] else { throw .unknownComponent(id) }
        guard let spec = registry.spec(kind) else { throw .unknownKind(kind) }
        var values: [ParamKey: ParamValue] = [:]
        for (key, value) in old.values {
            guard let parameter = spec.parameter(key) else { continue }
            switch parameter.domain.check(value) {
            case .ok, .outsideTypical: values[key] = value
            default: break
            }
        }
        return Component(id: id, kind: kind, name: old.name, parent: old.parent, values: values)
    }

    /// `root` and everything below it, parents before children.
    func subtree(of root: ComponentID) -> [ComponentID] {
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
