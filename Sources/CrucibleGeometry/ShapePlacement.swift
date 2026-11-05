import CrucibleCore
import Foundation

/// Where a new shape node goes and how it starts, the same for the window and the assistant.
public enum ShapePlacement {
    /// The tunnel new things go into when nothing says otherwise: the first one by id.
    public static func tunnel(in graph: ModelGraph) -> ComponentID? {
        graph.components.values.filter { $0.kind == "wind_tunnel" }.map(\.id).min()
    }

    /// A new node of `kind` and its id. It goes inside `target` when that is a shape, so it can add to it or cut it;
    /// else into `target` or the first tunnel, half a metre and a bit above the road.
    public static func addition(kind: String, into target: ComponentID?, graph: ModelGraph) -> (command: Command, id: ComponentID) {
        let id = graph.freshID(prefix: kind)
        let selected = target.flatMap { graph.components[$0] }
        let parent: ComponentID?
        var values: [ParamKey: ParamValue] = [:]
        if let selected, ShapeKinds.isShape(selected.kind) {
            parent = selected.id
        } else {
            parent = selected?.id ?? tunnel(in: graph)
            values["z"] = .number(0.75)
        }
        let title = ShapeKinds.all.first { $0.kind == kind }?.names[.ru] ?? kind
        let number = id.raw.dropFirst(kind.count)
        return (.add(Component(id: id, kind: kind, name: "\(title) \(number)", parent: parent, values: values)), id)
    }

    /// A mesh node for an imported file, placed like any new node; STL and OBJ carry no units, millimetres assumed.
    public static func meshAddition(hash: String, fileName: String, into target: ComponentID?, graph: ModelGraph)
        -> (command: Command, id: ComponentID)
    {
        let (command, id) = addition(kind: "mesh", into: target, graph: graph)
        guard case .add(var node) = command else { return (command, id) }
        node.name = fileName
        node.values["asset"] = .text(hash)
        node.values["fileName"] = .text(fileName)
        let usd = ["usd", "usda", "usdc", "usdz"].contains((fileName as NSString).pathExtension.lowercased())
        node.values["unit"] = .choice(usd ? "m" : "mm")
        return (.add(node), id)
    }
}
