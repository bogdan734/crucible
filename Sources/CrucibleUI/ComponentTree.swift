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

    private static func symbol(for kind: String) -> String { ShapeCatalog.symbol(for: kind) }
}

/// Drag a component onto another to put it inside.
struct ComponentTreeView: View {
    let nodes: [TreeNode]
    @Binding var selection: ComponentID?
    let onMove: (ComponentID, ComponentID) -> Void

    var body: some View {
        List(nodes, children: \.children, selection: $selection) { node in
            Label(node.title, systemImage: node.symbol)
                .draggable(node.id.raw)
                .dropDestination(for: String.self) { items, _ in
                    guard let dragged = items.first.map(ComponentID.init), dragged != node.id else { return false }
                    onMove(dragged, node.id)
                    return true
                }
        }
    }
}
