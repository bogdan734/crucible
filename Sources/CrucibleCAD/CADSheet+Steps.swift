import Foundation
import simd

extension CADSheet {
    /// How many places across, or up, a view may have written: more would run the numbers into each other.
    static let stepLimit = 8
    /// How far off square an edge may be and still run parallel to a side of the view, in mm.
    private static let square = 1e-4

    /// Where the edges that run parallel to a side of the view stand inside it: a step in the outline, a rib, the wall of a pocket. They are
    /// the places ordinates are written for, one for each edge: the end of it nearest the numbers (the top for a place across, the right
    /// end for one up), without a radius. Left out are the sides of the view's box, which the sizes already say; a section, whose cut
    /// repeats the views and whose hole walls are written as holes where they are circles; and an axis with more than `stepLimit` places.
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
        return (within(across, axis: 0), within(up, axis: 1))
    }

    /// Whether `value` is off the two sides `low` and `high`.
    private static func inside(_ value: Double, _ low: Double, _ high: Double) -> Bool { abs(value - low) > 1e-3 && abs(value - high) > 1e-3 }

    /// The places of one axis, or none when there are more than `stepLimit` different ones.
    private static func within(_ places: [Round], axis: Int) -> [Round] {
        Set(places.map { Int(($0.centre[axis] * 1000).rounded()) }).count <= stepLimit ? places : []
    }
}
