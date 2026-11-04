import CrucibleCore

/// The ⌘K search: finds parameters of the open model by what a person types.
@MainActor
public struct PaletteModel {
    public struct Result: Identifiable, Equatable, Sendable {
        public let component: ComponentID
        public let key: ParamKey
        public let title: String
        public let subtitle: String
        public let valueText: String
        public var id: String { "\(component.raw).\(key.raw)" }
    }

    public let store: ProjectStore
    public var lang: Lang

    public init(store: ProjectStore, lang: Lang = .ru) {
        self.store = store
        self.lang = lang
    }

    public func results(for query: String, selection: ComponentID?, limit: Int = 8) -> [Result] {
        let presenter = ParameterPresenter(lang: lang)
        let index = ParameterIndex(registry: store.registry, graph: store.graph)
        return index.search(query, preferring: selection, limit: limit).compactMap { hit in
            guard let component = store.graph.components[hit.component],
                let spec = store.registry.spec(component.kind), let parameter = spec.parameter(hit.key),
                let value = store.graph.value(of: hit.component, key: hit.key, registry: store.registry)
            else { return nil }
            return Result(
                component: hit.component, key: hit.key, title: presenter.title(of: parameter),
                subtitle: component.name, valueText: presenter.text(value, in: parameter.domain))
        }
    }
}
