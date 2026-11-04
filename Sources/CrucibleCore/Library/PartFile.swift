import Foundation

public enum LibraryError: Error, Equatable, Sendable {
    case unknownComponent(ComponentID)
    case unsupportedVersion(found: Int)
}

/// A part saved on its own: a component and everything under it, with the ids it had when saved.
/// Formulas inside it may name its own components; names that reached outside it were turned into numbers.
public struct PartFile: Codable, Sendable, Equatable {
    public static let formatVersion = 1
    public static let fileExtension = "cruciblepart"

    public var formatVersion: Int
    public var name: String
    /// Where its numbers come from, when they come from somewhere.
    public var source: String?
    /// The root first, without a parent; then the rest, parents before children.
    public var components: [Component]

    public var root: ComponentID { components[0].id }

    /// The subtree of `root` as a part. A formula that reads a component outside the part keeps its current value
    /// instead, so the part behaves the same wherever it is inserted.
    public init(_ root: ComponentID, of graph: ModelGraph, name: String, source: String? = nil, registry: ComponentRegistry) throws(LibraryError) {
        guard graph.components[root] != nil else { throw .unknownComponent(root) }
        let ids = graph.subtree(of: root)
        let inside = Set(ids)
        components = ids.map { id in
            var component = graph.components[id]!
            if id == root { component.parent = nil }
            for (key, formula) in component.formulas where !Self.staysInside(formula, of: id, root: root, inside: inside, graph: graph, registry: registry) {
                component.formulas[key] = nil
                if let value = graph.value(of: id, key: key, registry: registry) { component.values[key] = value }
            }
            return component
        }
        formatVersion = Self.formatVersion
        self.name = name
        self.source = source
    }

    /// Every name the formula reads resolves inside the part: `id.key` names a component of it, a plain name is
    /// found on the component or an ancestor up to the root.
    private static func staysInside(
        _ formula: Formula, of id: ComponentID, root: ComponentID, inside: Set<ComponentID>, graph: ModelGraph,
        registry: ComponentRegistry
    ) -> Bool {
        guard let names = try? formula.names() else { return false }
        return names.allSatisfy { name in
            if let dot = name.lastIndex(of: ".") { return inside.contains(ComponentID(String(name[..<dot]))) }
            var current: ComponentID? = id
            while let candidate = current, let component = graph.components[candidate] {
                if graph.parameter(ParamKey(name), of: component, registry: registry) != nil { return true }
                if candidate == root { return false }
                current = component.parent
            }
            return false
        }
    }
}
