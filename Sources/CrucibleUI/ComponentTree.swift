import CrucibleCore
import SwiftUI

struct TreeNode: Identifiable, Hashable {
    let id: ComponentID
    let title: String
    let symbol: String
    var children: [TreeNode]?
}

enum ComponentTree {
    /// Components nested under their parents, siblings in id order.
    static func nodes(graph: ModelGraph) -> [TreeNode] {
        func node(_ component: Component) -> TreeNode {
            let children = graph.components.values.filter { $0.parent == component.id }.sorted { $0.id < $1.id }.map(node)
            return TreeNode(
                id: component.id, title: component.name, symbol: symbol(for: component.kind),
                children: children.isEmpty ? nil : children)
        }
        return graph.components.values.filter { $0.parent == nil }.sorted { $0.id < $1.id }.map(node)
    }

    /// The ids of the nodes above `id`, outermost first; nil when it is not in the tree.
    static func path(to id: ComponentID, in nodes: [TreeNode]) -> [ComponentID]? {
        for node in nodes {
            if node.id == id { return [] }
            if let below = path(to: id, in: node.children ?? []) { return [node.id] + below }
        }
        return nil
    }

    private static func symbol(for kind: String) -> String { ShapeCatalog.symbol(for: kind) }
}

/// The model's tree as a CAD program shows it: open, and opening again above whatever gets chosen. Drag a component onto
/// another to put it inside.
struct ComponentTreeView: View {
    let nodes: [TreeNode]
    @Binding var selection: ComponentID?
    let onMove: (ComponentID, ComponentID) -> Void
    @State private var closed: Set<ComponentID> = []

    var body: some View {
        List(selection: $selection) {
            ForEach(nodes) { TreeRow(node: $0, closed: $closed, onMove: onMove) }
        }
        .onChange(of: selection, initial: true) {
            if let selection { closed.subtract(ComponentTree.path(to: selection, in: nodes) ?? []) }
        }
    }
}

private struct TreeRow: View {
    let node: TreeNode
    @Binding var closed: Set<ComponentID>
    let onMove: (ComponentID, ComponentID) -> Void

    var body: some View {
        if let children = node.children {
            DisclosureGroup(isExpanded: Binding(
                get: { !closed.contains(node.id) },
                set: { if $0 { closed.remove(node.id) } else { closed.insert(node.id) } })
            ) {
                ForEach(children) { TreeRow(node: $0, closed: $closed, onMove: onMove) }
            } label: {
                label
            }
            .tag(node.id)
        } else {
            label.tag(node.id)
        }
    }

    private var label: some View {
        Label(node.title, systemImage: node.symbol)
            .draggable(node.id.raw)
            .dropDestination(for: String.self) { items, _ in
                guard let dragged = items.first.map(ComponentID.init), dragged != node.id else { return false }
                onMove(dragged, node.id)
                return true
            }
    }
}
