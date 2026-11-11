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

    /// How far a leader may run from its circle to the elbow, shortest first, in mm: a longer one gets the text out of a crowd.
    static let elbowLengths: [Double] = [7, 14, 21]

    /// The leader of a diameter or a radius: from the circle at `angle` degrees out to an elbow and along a shoulder that carries the
    /// text. `inward` runs it the other way, from the same point on the circle toward its centre, and `length` is how far it runs to
    /// the elbow. A leader that runs straight up or down has its text on the right, whatever the rounding of its angle says.
    static func note(
        from centre: SIMD2<Double>, radius: Double, angle: Double, inward: Bool = false, length: Double = elbowLengths[0], text: String
    ) -> Note {
        let outward = SIMD2(cos(angle * .pi / 180), sin(angle * .pi / 180))
        let direction = inward ? -outward : outward
        let start = centre + outward * radius
        let elbow = start + direction * length
        let side = direction.x > -1e-9 ? 1.0 : -1.0
        // A capital is about 0.8 of its height wide; the shoulder runs under the whole text.
        let shoulder = elbow + SIMD2(side * (2 + Double(text.count) * 0.8 * textHeight), 0)
        let at = SIMD2(elbow.x + side, elbow.y + 0.8)
        let anchor: Anchor = side > 0 ? .left : .right
        return Note(
            items: [.polyline([start, elbow, shoulder], .dimension), arrow(at: start, toward: direction), .text(text, at: at, height: textHeight, anchor: anchor)],
            line: [start, elbow, shoulder], text: Box(of: text, at: at, height: textHeight, anchor: anchor))
    }

    /// The ways a leader can run out of a whole circle, the likeliest first: out of each of `angles`, in degrees, in that order, and then
    /// the same from inside for a circle with room for the elbow there, each at the shortest length and then at the longer ones.
    static func leaders(from centre: SIMD2<Double>, radius: Double, angles: [Double], text: String) -> [Note] {
        var notes: [Note] = []
        for length in elbowLengths {
            for inward in radius > length ? [false, true] : [false] {
                for angle in angles { notes.append(note(from: centre, radius: radius, angle: angle, inward: inward, length: length, text: text)) }
            }
        }
        return notes
    }

    /// The directions round a circle every 15 degrees, `angle` first and then the nearest on either side.
    static func directions(nearest angle: Double) -> [Double] {
        var offsets: [Double] = [0]
        for step in 1...11 { offsets += [Double(step) * 15, -Double(step) * 15] }
        offsets.append(180)
        return offsets.map { angle + $0 }
    }

    /// The ways a leader can run out of an arc, the likeliest first: from the middle of the arc, then leaning to one side and the other as
    /// far as the arc goes (keeping 5 degrees off its ends), then the same from inside the circle, each at the shortest length and then
    /// at the longer ones. The circle of an arc is not drawn whole, so its inside is as free as its outside.
    static func leaders(for arc: CADDrawing.Arc, centre: SIMD2<Double>, radius: Double, text: String) -> [Note] {
        let offsets = [0.0, 20, -20, 40, -40, 60, -60, 80, -80].filter { abs($0) <= max(arc.span / 2 - 5, 0) }
        var notes: [Note] = []
        for length in elbowLengths {
            for inward in [false, true] {
                for offset in offsets {
                    notes.append(note(from: centre, radius: radius, angle: arc.middle + offset, inward: inward, length: length, text: text))
                }
            }
        }
        return notes
    }

    /// The first of `candidates` that costs nothing in `clearance`, or the one that costs least (the first of those).
    static func place(_ candidates: [Note], among clearance: Clearance) -> Note {
        var best: (note: Note, cost: Int)?
        for candidate in candidates {
            let cost = clearance.cost(of: candidate)
            if cost == 0 { return candidate }
            if best.map({ cost < $0.cost }) ?? true { best = (candidate, cost) }
        }
        return best!.note
    }

    /// The leader of an arc that costs least in `clearance`: the first of `leaders(for:centre:radius:text:)` that costs nothing.
    static func place(_ arc: CADDrawing.Arc, centre: SIMD2<Double>, radius: Double, text: String, among clearance: Clearance) -> Note {
        place(leaders(for: arc, centre: centre, radius: radius, text: text), among: clearance)
    }
}
