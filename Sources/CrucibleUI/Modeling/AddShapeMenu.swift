import CrucibleCAD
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
        case "cad_part": "pencil.and.ruler"
        case "naca_wing": "airplane"
        case "ahmed_body": "car.side"
        case "car_body": "car"
        case "wheel": "circle.circle.fill"
        default: "square.dashed"
        }
    }
}

/// The toolbar menu that adds any shape node.
struct AddShapeMenu: View {
    let onAdd: (String) -> Void
    let onImport: () -> Void
    /// Makes a CAD part; nil where FreeCAD is not installed.
    let onAddCAD: (() -> Void)?

    var body: some View {
        Menu("Добавить", systemImage: "plus") {
            ForEach(ShapeCatalog.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.kinds, id: \.self) { kind in
                        Button(ShapeCatalog.title(of: kind), systemImage: ShapeCatalog.symbol(for: kind)) { onAdd(kind) }
                    }
                }
            }
            Section("CAD") {
                Button("Деталь CAD", systemImage: ShapeCatalog.symbol(for: CADPart.kind)) { onAddCAD?() }
                    .disabled(onAddCAD == nil)
            }
            Section("Файл") {
                Button("Сетка из файла (STL, OBJ, USDZ)…", systemImage: "square.and.arrow.down", action: onImport)
            }
        }
    }
}
