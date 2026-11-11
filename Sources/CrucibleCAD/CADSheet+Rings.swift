import Foundation
import simd

extension CADSheet {
    /// The pieces a view draws of one circle, and how much of a turn they cover between them: a shaft seen end on, with a keyway or a
    /// flat, is a circle with a piece out of it.
    struct Ring {
        var centre: SIMD2<Double>
        var radius: Double
        /// The longest first: a leader is tried on it before the others.
        var pieces: [CADDrawing.Arc]
        /// In degrees; where pieces lie on one another it counts once.
        var covered: Double

        /// A circle that is more than half drawn is sized by its diameter, like a whole one, and not by a radius.
        var isMajor: Bool { covered > 180 + 1e-3 }
    }

    /// The arcs of a view as rings: arcs of one centre and one radius, to a thousandth of a millimetre, lie on one circle.
    static func rings(of arcs: [CADDrawing.Arc]) -> [Ring] {
        var groups: [[CADDrawing.Arc]] = []
        for arc in arcs {
            if let found = groups.firstIndex(where: { simd_distance($0[0].centre, arc.centre) < 1e-3 && abs($0[0].radius - arc.radius) < 1e-3 }) {
                groups[found].append(arc)
            } else {
                groups.append([arc])
            }
        }
        return groups.map { pieces in
            Ring(
                centre: pieces[0].centre, radius: pieces[0].radius,
                pieces: pieces.sorted { $0.span != $1.span ? $0.span > $1.span : $0.middle < $1.middle }, covered: covered(by: pieces))
        }
    }

    /// How many degrees of one circle the pieces cover between them.
    private static func covered(by pieces: [CADDrawing.Arc]) -> Double {
        var spans: [(start: Double, end: Double)] = []
        for piece in pieces {
            var start = (piece.middle - piece.span / 2).truncatingRemainder(dividingBy: 360)
            if start < 0 { start += 360 }
            if start + piece.span > 360 {
                spans += [(start, 360), (0, start + piece.span - 360)]
            } else {
                spans.append((start, start + piece.span))
            }
        }
        var total = 0.0, reach = 0.0
        for span in spans.sorted(by: { $0.start < $1.start }) where span.end > reach {
            total += span.end - max(span.start, reach)
            reach = span.end
        }
        return total
    }
}
