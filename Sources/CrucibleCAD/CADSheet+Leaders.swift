import Foundation
import simd

extension CADSheet {
    /// A leader and its text as they would stand, to be tried against what is drawn: `line` runs from the tip of the arrow along the
    /// elbow to the end of the shoulder under the text.
    struct Note {
        var items: [Item]
        var line: [SIMD2<Double>]
        var text: Box
    }

    /// The leader of a diameter or a radius: from the circle at `angle` degrees out to an elbow and along a shoulder that carries the
    /// text. `inward` runs it the other way, from the same point on the circle toward its centre.
    static func note(from centre: SIMD2<Double>, radius: Double, angle: Double, inward: Bool = false, text: String) -> Note {
        let outward = SIMD2(cos(angle * .pi / 180), sin(angle * .pi / 180))
        let direction = inward ? -outward : outward
        let start = centre + outward * radius
        let elbow = start + direction * 7
        let side = direction.x >= 0 ? 1.0 : -1.0
        // A capital is about 0.8 of its height wide; the shoulder runs under the whole text.
        let shoulder = elbow + SIMD2(side * (2 + Double(text.count) * 0.8 * textHeight), 0)
        let at = SIMD2(elbow.x + side, elbow.y + 0.8)
        let anchor: Anchor = side > 0 ? .left : .right
        return Note(
            items: [.polyline([start, elbow, shoulder], .dimension), arrow(at: start, toward: direction), .text(text, at: at, height: textHeight, anchor: anchor)],
            line: [start, elbow, shoulder], text: Box(of: text, at: at, height: textHeight, anchor: anchor))
    }

    static func leader(from centre: SIMD2<Double>, radius: Double, angle: Double, text: String) -> [Item] {
        note(from: centre, radius: radius, angle: angle, text: text).items
    }

    /// The ways a leader can run out of an arc, the likeliest first: from the middle of the arc, then leaning to one side and the other as
    /// far as the arc goes (keeping 5 degrees off its ends), then the same from inside the circle.
    static func leaders(for arc: CADDrawing.Arc, centre: SIMD2<Double>, radius: Double, text: String) -> [Note] {
        let offsets = [0.0, 20, -20, 40, -40, 60, -60, 80, -80].filter { abs($0) <= max(arc.span / 2 - 5, 0) }
        return [false, true].flatMap { inward in
            offsets.map { note(from: centre, radius: radius, angle: arc.middle + $0, inward: inward, text: text) }
        }
    }

    /// The first leader of an arc that runs into nothing in `clearance`, or the one that runs into least.
    static func place(_ arc: CADDrawing.Arc, centre: SIMD2<Double>, radius: Double, text: String, among clearance: Clearance) -> Note {
        var best: (note: Note, hits: Int)?
        for candidate in leaders(for: arc, centre: centre, radius: radius, text: text) {
            let hits = clearance.hits(candidate)
            if hits == 0 { return candidate }
            if best.map({ hits < $0.hits }) ?? true { best = (candidate, hits) }
        }
        return best!.note
    }
}
