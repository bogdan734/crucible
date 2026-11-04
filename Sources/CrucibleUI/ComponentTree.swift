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

    private static func symbol(for kind: String) -> String {
        switch kind {
        case "wind_tunnel": "wind"
        case "primitive": "cube"
        default: "square.dashed"
        }
    }
}

struct ComponentTreeView: View {
    let nodes: [TreeNode]
    @Binding var selection: ComponentID?

    var body: some View {
        List(nodes, children: \.children, selection: $selection) { node in
            Label(node.title, systemImage: node.symbol)
        }
    }
}
