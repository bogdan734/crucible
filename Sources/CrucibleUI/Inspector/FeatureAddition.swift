import CrucibleCAD
import CrucibleGeometry
import Foundation

/// A step the window adds with one click. The numbers fit the part as it stands, on its top and at its middle, and the person
/// changes them in the tree afterwards.
public enum FeatureAddition: Hashable, Sendable {
    case box, cylinder, extrude, cut, hole, fillet, chamfer

    var title: String {
        switch self {
        case .box: "Ящик"
        case .cylinder: "Цилиндр"
        case .extrude: "Выдавить"
        case .cut: "Вырезать"
        case .hole: "Отверстие"
        case .fillet: "Скруглить"
        case .chamfer: "Фаска"
        }
    }

    /// The steps that go after `recipe`, whose solid stands in `bounds` (metres). They build on its result.
    func features(for recipe: CADPartRecipe, in bounds: AABB) -> [CADFeature] {
        let result = recipe.result ?? recipe.features.last?.id ?? ""
        let taken = Set(recipe.features.map(\.id))
        func fresh(_ prefix: String) -> String {
            var number = 1
            while taken.contains("\(prefix)\(number)") { number += 1 }
            return "\(prefix)\(number)"
        }
        // Millimetres to the micrometre, as the tree shows them.
        func mm(_ value: Double) -> CADValue { .number((value * 1000).rounded() / 1000) }

        let low = bounds.min * 1000, high = bounds.max * 1000, size = high - low
        let middle = (low + high) / 2
        // A feature is half the part's wide side, at most 10 mm.
        let width = Swift.min(10, Swift.max(size.x, size.y) / 2)
        let edge = Swift.min(1, Swift.min(size.x, size.y, size.z) / 10)
        let corner = [mm(middle.x - width / 2), mm(middle.y - width / 2)]

        switch self {
        case .box:
            let name = fresh("box"), join = fresh("union")
            return [.box(name, size: [mm(width), mm(width), mm(width)], at: corner + [mm(high.z)]), .union(join, base: result, tool: name)]
        case .cylinder:
            let name = fresh("cylinder"), join = fresh("union")
            return [
                .cylinder(name, radius: mm(width / 2), height: mm(width), at: [mm(middle.x), mm(middle.y), mm(high.z)]),
                .union(join, base: result, tool: name),
            ]
        case .extrude:
            let patch = CADSketch.rectangle(width: mm(width), height: mm(width), at: corner, plane: .xy, offset: mm(high.z))
            return [.pad(fresh("pad"), sketch: patch, distance: mm(width / 2), base: result)]
        case .cut:
            // The pocket starts below the top and ends a millimetre above it, so that the cut opens through the top.
            let depth = Swift.min(width / 2, size.z / 2)
            let pocket = CADSketch.rectangle(width: mm(width), height: mm(width), at: corner, plane: .xy, offset: mm(high.z - depth))
            return [.pocket(fresh("pocket"), sketch: pocket, distance: mm(depth + 1), base: result)]
        case .hole:
            let name = fresh("hole")
            return [
                .cylinder(name, radius: mm(width * 0.3), height: mm(size.z + 2), at: [mm(middle.x), mm(middle.y), mm(low.z - 1)]),
                .cut(fresh("drill"), base: result, tool: name),
            ]
        case .fillet:
            return [.fillet(fresh("fillet"), base: result, radius: mm(edge))]
        case .chamfer:
            return [CADFeature(kind: .chamfer, id: fresh("chamfer"), base: result, distance: mm(edge), edges: "all")]
        }
    }
}
