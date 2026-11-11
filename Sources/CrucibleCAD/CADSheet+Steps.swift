import Foundation
import simd

extension CADSheet {
    /// How many places across, or up, a view may have written: more would run the numbers into each other.
    static let stepLimit = 8
    /// How far off square an edge may be and still run parallel to a side of the view, in mm.
    private static let square = 1e-4
    /// How far an arc turns, in degrees, to round off the end of a slot or a bar: half a circle. A rounded corner or a fillet turns less, and
    /// the tips of those would only crowd the sheet, a gear's root fillets alone give a dozen.
    private static let roundEnd = 179.9

    /// Where the edges that run parallel to a side of the view stand inside it: a step in the outline, a rib, the wall of a pocket. They are
    /// the places ordinates are written for, one for each edge: the end of it nearest the numbers (the top for a place across, the right
    /// end for one up), without a radius. So is the tip of an arc that turns half a circle or more, the rounded end of a slot, which has
    /// no edge of its own to stand at, unless it is one piece of a ring; the ends of that arc stand where its straight edges do, and are
    /// written once. Left out are the
    /// sides of the view's box, which the sizes already say; a section, whose cut repeats the views and whose hole walls are written as
    /// holes where they are circles; and an axis with more than `stepLimit` places.
    static func steps(of view: CADDrawing.View) -> (across: [Round], up: [Round]) {
        guard view.cut == nil else { return ([], []) }
        let box = view.bounds
        var across: [Round] = []
        var up: [Round] = []
        for stroke in view.visible {
            guard case .line(let points) = stroke, points.count == 2 else { continue }
            let (from, to) = (points[0], points[1])
            if abs(from.x - to.x) < square, abs(from.y - to.y) > 1e-3, inside(from.x, box.low.x, box.high.x) {
                across.append((SIMD2(from.x, max(from.y, to.y)), 0))
            } else if abs(from.y - to.y) < square, abs(from.x - to.x) > 1e-3, inside(from.y, box.low.y, box.high.y) {
                up.append((SIMD2(max(from.x, to.x), from.y), 0))
            }
        }
        for arc in view.arcs where arc.span > roundEnd && !closes(arc, among: view.arcs) {
            for tip in arc.extremes {
                if abs(tip.y - arc.centre.y) < square {
                    if inside(tip.x, box.low.x, box.high.x) { across.append((tip, 0)) }
                } else if inside(tip.y, box.low.y, box.high.y) {
                    up.append((tip, 0))
                }
            }
        }
        return (within(across, axis: 0), within(up, axis: 1))
    }

    /// Whether the arcs on the circle of `arc` turn all the way round together: a ring cut in pieces, which ends nothing.
    private static func closes(_ arc: CADDrawing.Arc, among arcs: [CADDrawing.Arc]) -> Bool {
        let turn = arcs.filter { simd_distance($0.centre, arc.centre) < 1e-3 && abs($0.radius - arc.radius) < 1e-3 }.reduce(0) { $0 + $1.span }
        return turn > 2 * roundEnd
    }

    /// Whether `value` is off the two sides `low` and `high`.
    private static func inside(_ value: Double, _ low: Double, _ high: Double) -> Bool { abs(value - low) > 1e-3 && abs(value - high) > 1e-3 }

    /// The places of one axis, or none when there are more than `stepLimit` different ones.
    private static func within(_ places: [Round], axis: Int) -> [Round] {
        Set(places.map { Int(($0.centre[axis] * 1000).rounded()) }).count <= stepLimit ? places : []
    }
}
