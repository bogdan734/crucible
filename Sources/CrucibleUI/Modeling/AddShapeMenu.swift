import CrucibleCore
import CrucibleGeometry
import SwiftUI

/// Shape kinds as the interface offers them: groups, titles and icons.
enum ShapeCatalog {
    static let groups: [(title: String, kinds: [String])] = [
        ("Тела", ["sphere", "box", "cylinder", "cone", "torus", "capsule", "ellipsoid"]),
        ("Из эскиза", ["extrude", "revolve", "loft"]),
        ("Сборка", ["group"]),
    ]

    static func title(of kind: String) -> String { ShapeKinds.all.first { $0.kind == kind }?.names[.ru] ?? kind }

    static func symbol(for kind: String) -> String {
        switch kind {
        case "wind_tunnel": "wind"
        case "group": "square.stack.3d.up"
        case "sphere": "circle"
        case "box": "cube"
        case "cylinder": "cylinder"
        case "cone": "cone"
        case "torus": "circle.circle"
        case "capsule": "capsule"
        case "ellipsoid": "oval"
        case "extrude": "square.on.square.dashed"
        case "revolve": "arrow.trianglehead.2.clockwise.rotate.90"
        case "loft": "square.3.layers.3d"
        case "mesh": "cube.transparent"
        case "naca_wing": "airplane"
        case "ahmed_body": "car.side"
        case "car_body": "car"
        case "wheel": "circle.circle.fill"
        default: "square.dashed"
        }
    }

    /// A mesh node for an imported file, placed like any new node; STL and OBJ carry no units, millimetres assumed.
    static func meshAddition(hash: String, fileName: String, selection: ComponentID?, graph: ModelGraph) -> (Command, ComponentID) {
        let (command, id) = addition(kind: "mesh", selection: selection, graph: graph)
        guard case .add(var node) = command else { return (command, id) }
        node.name = fileName
        node.values["asset"] = .text(hash)
        node.values["fileName"] = .text(fileName)
        let usd = ["usd", "usda", "usdc", "usdz"].contains((fileName as NSString).pathExtension.lowercased())
        node.values["unit"] = .choice(usd ? "m" : "mm")
        return (.add(node), id)
    }

    /// A new node of `kind` and its id. It goes inside the selected shape, so it can add to it or cut it; else
    /// into the selected component or the first tunnel, half a metre and a bit above the road.
    static func addition(kind: String, selection: ComponentID?, graph: ModelGraph) -> (Command, ComponentID) {
        let id = graph.freshID(prefix: kind)
        let selected = selection.flatMap { graph.components[$0] }
        let parent: ComponentID?
        var values: [ParamKey: ParamValue] = [:]
        if let selected, ShapeKinds.isShape(selected.kind) {
            parent = selected.id
        } else {
            parent = selected?.id ?? graph.components.values.filter { $0.kind == "wind_tunnel" }.map(\.id).min()
            values["z"] = .number(0.75)
        }
        let number = id.raw.dropFirst(kind.count)
        let node = Component(id: id, kind: kind, name: "\(title(of: kind)) \(number)", parent: parent, values: values)
        return (.add(node), id)
    }
}

/// The toolbar menu that adds any shape node.
struct AddShapeMenu: View {
    let onAdd: (String) -> Void
    let onImport: () -> Void

    var body: some View {
        Menu("Добавить", systemImage: "plus") {
            ForEach(ShapeCatalog.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.kinds, id: \.self) { kind in
                        Button(ShapeCatalog.title(of: kind), systemImage: ShapeCatalog.symbol(for: kind)) { onAdd(kind) }
                    }
                }
            }
            Section("Файл") {
                Button("Сетка из файла (STL, OBJ, USDZ)…", systemImage: "square.and.arrow.down", action: onImport)
            }
        }
    }
}
