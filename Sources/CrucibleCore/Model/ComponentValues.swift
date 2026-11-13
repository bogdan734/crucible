/// One component's values as a solver reads them, each the formula's result, else the stored value, else the kind's default: a number
/// in SI, an integer, a choice. A value missing or of another type reads as NaN, 0 or nothing, for the solver's own checks to refuse.
public struct ComponentValues {
    public let graph: ModelGraph
    public let registry: ComponentRegistry
    public let id: ComponentID

    public init(graph: ModelGraph, registry: ComponentRegistry, id: ComponentID) {
        self.graph = graph
        self.registry = registry
        self.id = id
    }

    public func number(_ key: String) -> Double {
        if case .number(let value) = graph.value(of: id, key: ParamKey(key), registry: registry) { return value }
        return .nan
    }

    public func integer(_ key: String) -> Int {
        if case .integer(let value) = graph.value(of: id, key: ParamKey(key), registry: registry) { return value }
        return 0
    }

    public func choice(_ key: String) -> String {
        if case .choice(let value) = graph.value(of: id, key: ParamKey(key), registry: registry) { return value }
        return ""
    }
}
