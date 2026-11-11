import Foundation
import simd

extension CADSheet {
    /// A corner of a view cut off at 45°: the middle of the cut, the corner that is gone (where the two edges would have met) and the
    /// length of the cut along each edge.
    struct Chamfer: Equatable {
        var middle: SIMD2<Double>
        var corner: SIMD2<Double>
        var leg: Double
    }

    /// The smallest cut a drawing writes, in mm: a smaller one is no more than a mark on the corner.
    private static let smallestChamfer = 0.1
    /// How far from level, plumb or equal two directions or lengths of an edge can be and still count as such.
    private static let chamferTolerance = 1e-4

    /// The corners a view shows cut off at 45°: a straight line whose legs across and up are equal, with a horizontal edge at one end and
    /// a vertical edge at the other that both run away from the corner they would have met in. (A diagonal that both edges run to is the
    /// long side of a triangle; one that a vertical and a horizontal edge leave the other way is no corner cut at all.)
    static func chamfers(of view: CADDrawing.View) -> [Chamfer] {
        let runs = view.visible.compactMap { stroke -> [SIMD2<Double>]? in
            if case .line(let points) = stroke, points.count >= 2 { points } else { nil }
        }
        /// The directions the edges that meet at `end` leave it in, as unit vectors.
        func leaving(_ end: SIMD2<Double>) -> [SIMD2<Double>] {
            var found: [SIMD2<Double>] = []
            for points in runs {
                if simd_distance(points[0], end) < chamferTolerance { found.append(simd_normalize(points[1] - points[0])) }
                if simd_distance(points[points.count - 1], end) < chamferTolerance {
                    found.append(simd_normalize(points[points.count - 2] - points[points.count - 1]))
                }
            }
            return found
        }
        var found: [Chamfer] = []
        for points in runs where points.count == 2 {
            let (a, b) = (points[0], points[1])
            let across = b - a
            guard abs(abs(across.x) - abs(across.y)) < chamferTolerance, abs(across.x) >= smallestChamfer else { continue }
            for (horizontal, vertical) in [(a, b), (b, a)] {
                let corner = SIMD2(vertical.x, horizontal.y)
                let level = leaving(horizontal).contains { abs($0.y) < chamferTolerance && $0.x * (corner.x - horizontal.x) < 0 }
                let plumb = leaving(vertical).contains { abs($0.x) < chamferTolerance && $0.y * (corner.y - vertical.y) < 0 }
                if level && plumb {
                    found.append(Chamfer(middle: (a + b) / 2, corner: corner, leg: abs(across.x)))
                    break
                }
            }
        }
        return found
    }

    /// The cuts of one view: the size of each once, the largest first, with the count when there are several ("2× 1×45°"), on a leader
    /// from the middle of the cut farthest up and to the right, out toward the corner that is gone unless something stands there (see
    /// `place`). A size already in `known` was written on an earlier view and is left out; the sizes written here join it.
    static func bevels(
        of chamfers: [Chamfer], at point: (SIMD2<Double>) -> SIMD2<Double>, among clearance: Clearance, known: inout Set<Double>
    ) -> (items: [Item], written: [String]) {
        var items: [Item] = []
        var texts: [String] = []
        var clearance = clearance
        for thousandths in Set(chamfers.map { ($0.leg * 1000).rounded() }).sorted(by: >) where !known.contains(thousandths) {
            known.insert(thousandths)
            let same = chamfers.filter { ($0.leg * 1000).rounded() == thousandths }
            guard let chosen = same.max(by: { $0.middle.x + $0.middle.y < $1.middle.x + $1.middle.y }) else { continue }
            let text = (same.count > 1 ? "\(same.count)× " : "") + written(chosen.leg) + "×45°"
            let gone = chosen.corner - chosen.middle
            let angle = atan2(gone.y, gone.x) * 180 / .pi
            let note = place(leaders(from: point(chosen.middle), radius: 0, angles: directions(nearest: angle), text: text), among: clearance)
            clearance.add(note.items)
            items += note.items
            texts.append(text)
        }
        return (items, texts)
    }
}
