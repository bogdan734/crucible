import CrucibleCAD
import CrucibleGeometry
import Foundation

/// A step the window adds with one click. The numbers fit the part as it stands, on its top and at its middle, and the person
/// changes them in the tree afterwards.
public enum FeatureAddition: Hashable, Sendable {
    case box, cylinder, sphere, gear, text, extrude, cut, hole, holeRow, holeCircle, fillet, chamfer, shell, mirror

    var title: String {
        switch self {
        case .box: "Ящик"
        case .cylinder: "Цилиндр"
        case .sphere: "Шар"
        case .gear: "Шестерня"
        case .text: "Текст"
        case .extrude: "Выдавить"
        case .cut: "Вырезать"
        case .hole: "Отверстие"
        case .holeRow: "Ряд отверстий"
        case .holeCircle: "Отверстия по кругу"
        case .fillet: "Скруглить"
        case .chamfer: "Фаска"
        case .shell: "Оболочка"
        case .mirror: "Зеркало"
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
        case .sphere:
            // Half sunk into the top: a ball that only touched it would be joined at a point.
            let name = fresh("sphere"), join = fresh("union")
            return [.sphere(name, radius: mm(width / 2), at: [mm(middle.x), mm(middle.y), mm(high.z)]), .union(join, base: result, tool: name)]
        case .gear:
            // Twelve teeth, as wide across the tips as the other steps are, but of a module of at least 0.5, the least that is built.
            let name = fresh("gear"), join = fresh("union")
            let module = Swift.max(0.5, (width / 14 * 20).rounded() / 20)
            return [
                .gear(name, module: mm(module), teeth: 12, height: mm(width / 2), at: [mm(middle.x), mm(middle.y), mm(high.z)]),
                .union(join, base: result, tool: name),
            ]
        case .text:
            // The word "Текст" raised by the thickness the other steps use, in the middle of the top: capitals of at most 5 mm and of
            // at most a quarter of the narrower side, so that the word stays on the face.
            let name = fresh("text"), join = fresh("union")
            let capitals = Swift.min(5, Swift.min(size.x, size.y) / 4)
            return [
                .text(name, "Текст", capHeight: mm(capitals), height: mm(edge), at: [mm(middle.x), mm(middle.y), mm(high.z)], centered: true),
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
        case .holeRow:
            // Three holes along the longer side, a quarter of it apart, in the middle of the other.
            let name = fresh("hole"), row = fresh("row")
            let alongX = size.x >= size.y
            let pitch = Swift.max(size.x, size.y) / 4
            let first = alongX ? [mm(middle.x - pitch), mm(middle.y)] : [mm(middle.x), mm(middle.y - pitch)]
            return [
                .cylinder(name, radius: mm(Swift.min(pitch, size.x, size.y) / 5), height: mm(size.z + 2), at: first + [mm(low.z - 1)]),
                .linearArray(row, base: name, count: 3, step: [mm(alongX ? pitch : 0), mm(alongX ? 0 : pitch), 0]),
                .cut(fresh("drill"), base: result, tool: row),
            ]
        case .holeCircle:
            // Six holes on a circle about the middle; the circle and the holes are tenths of the narrower side, so they fit.
            let name = fresh("hole"), ring = fresh("ring")
            let span = Swift.min(size.x, size.y)
            return [
                .cylinder(
                    name, radius: mm(span * 0.05), height: mm(size.z + 2), at: [mm(middle.x + span * 0.3), mm(middle.y), mm(low.z - 1)]),
                .circularArray(ring, base: name, count: 6, axis: "z", at: [mm(middle.x), mm(middle.y), mm(low.z)]),
                .cut(fresh("drill"), base: result, tool: ring),
            ]
        case .fillet:
            return [.fillet(fresh("fillet"), base: result, radius: mm(edge))]
        case .chamfer:
            return [CADFeature(kind: .chamfer, id: fresh("chamfer"), base: result, distance: mm(edge), edges: "all")]
        case .shell:
            // A wall of a tenth of the thinnest side, at most 2 mm, with the top open.
            let wall = Swift.min(2, Swift.min(size.x, size.y, size.z) / 10)
            return [.shell(fresh("shell"), base: result, distance: mm(wall), faces: ["top"])]
        case .mirror:
            // The plane is the part's right end, so that the copy stands beside it and shares that face.
            return [.mirror(fresh("mirror"), base: result, axis: "x", at: [mm(high.x), 0, 0])]
        }
    }
}
