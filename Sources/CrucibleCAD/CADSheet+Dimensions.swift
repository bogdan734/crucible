import Foundation
import simd

extension CADSheet {
    static let textHeight = 3.5
    static let arrowLength = 2.5
    /// How far a dimension line stands from the view it measures, and how far its number stands from the line.
    private static let offset = 9.0
    private static let numberGap = 1.5

    private enum Axis { case width, height, depth }

    /// What a view shows along the sheet's horizontal and vertical.
    private static func axes(of side: CADDrawing.Side) -> (horizontal: Axis?, vertical: Axis?) {
        switch side {
        case .front, .back: (.width, .height)
        case .top, .bottom: (.width, .depth)
        case .left, .right: (.depth, .height)
        case .iso: (nil, nil)
        }
    }

    /// The sizes a diameter gives: the two that a view shows across and up when a circle is the whole of its outline, such as the
    /// top of a disc or a cup. The circle is sized with the holes, so the width or depth that equals it is not written again.
    private static func given(by views: [Placed]) -> Set<Axis> {
        var axes: Set<Axis> = []
        for view in views {
            let size = view.bounds.size
            guard rounds(of: view.view).contains(where: { abs(2 * $0.radius - size.x) < 1e-3 && abs(2 * $0.radius - size.y) < 1e-3 }) else { continue }
            let shown = Self.axes(of: view.view.side)
            axes.formUnion([shown.horizontal, shown.vertical].compactMap { $0 })
        }
        return axes
    }

    /// The sizes of the part and of its round holes, as lines and texts beside the views. Each size is written once: the width,
    /// the height and the depth on the first view in the order front, top, left, right, back, bottom that shows it (not one that a
    /// circle which is the whole outline of a view gives, see `given(by:)`), then each
    /// diameter on the view where the hole is a circle, the largest first, with the count when there are several of one size; a
    /// hole cut for a thread has the thread in place of the diameter, one that stops short has its depth to the floor after it
    /// ("Ø9.5 ↧4.5"), so that holes of one size at two depths are two notes, and a countersink or a bevelled mouth the angle it
    /// includes ("Ø24 ×90°"). A round hole also gets centre lines, and holes that stand
    /// on one circle at equal angles apart, the circle with its diameter. After the diameters of a view come where its holes and its
    /// edges parallel to its sides stand (ordinates from its corner; the edges of a view that are at the places of an earlier view,
    /// the side of a round part, are not written again), the diameter of a circle it draws in pieces that cover more than half a turn
    /// (a shaft seen end on, with a keyway), the radius of its rounded corners and the size of the corners it shows cut off at 45°
    /// ("2×45°", each size once on the first view that shows it). `placed` are the views
    /// of the grid, not the isometric one. A section comes last: it shows the half of the part that is left, which may be narrower
    /// than the whole.
    static func dimensions(of placed: [Placed], reserved: [Box] = [], on paper: Paper, fits: [Double: String] = [:]) -> (items: [Item], written: [String]) {
        let order: [CADDrawing.Side] = [.front, .top, .left, .right, .back, .bottom]
        let ordered = order.compactMap { side in placed.first { $0.view.side == side } }
        let views = ordered.filter { $0.view.cut == nil } + ordered.filter { $0.view.cut != nil }
        var items: [Item] = []
        var texts: [String] = []

        let covered = given(by: views)
        for axis in [Axis.width, .height, .depth] where !covered.contains(axis) {
            for view in views {
                let shown = axes(of: view.view.side)
                if shown.horizontal == axis {
                    let text = written(view.bounds.size.x)
                    items += horizontal(view.low, view.high, text: text)
                    texts.append(text)
                } else if shown.vertical == axis {
                    let text = written(view.bounds.size.y)
                    items += vertical(view.low, view.high, text: text)
                    texts.append(text)
                } else {
                    continue
                }
                break
            }
        }

        // The notes of a view (a hole's size, a radius) are written where they run into none of the lines drawn, the sizes above, the numbers
        // of the ordinates, and the notes written before them.
        var clearance = Clearance(placed.flatMap { $0.items() } + items, reserved: reserved, on: paper)
        var stepped: [(across: Set<Int>, up: Set<Int>)] = []
        var chamfered: Set<Double> = []
        for view in views {
            let circles = rounds(of: view.view)
            var edges = steps(of: view.view)
            // The steps of a view that has the places of an earlier one, across and up, are not written again: the front and the side of a
            // round part.
            func distances(_ round: Round, _ axis: Int) -> Int { Int(((round.centre[axis] - view.bounds.low[axis]) * 1000).rounded()) }
            let own = (across: Set(edges.across.map { distances($0, 0) }), up: Set(edges.up.map { distances($0, 1) }))
            if stepped.contains(where: { $0 == own }) { edges = ([], []) } else { stepped.append(own) }
            let places = ordinates(of: spots(of: circles, threads: view.view.threads, bores: view.view.bores), steps: edges, in: view)
            clearance.add(places.items)
            let holes = holeSizes(
                circles, threads: view.view.threads, bores: view.view.bores, at: view.point, factor: view.scale.factor, among: clearance, fits: fits)
            clearance.add(holes.items)
            let roundings = radii(of: view.view.arcs, at: view.point, factor: view.scale.factor, among: clearance, fits: fits)
            clearance.add(roundings.items)
            let bevels = Self.bevels(of: chamfers(of: view.view), at: view.point, among: clearance, known: &chamfered)
            clearance.add(bevels.items)
            items += holes.items + places.items + roundings.items + bevels.items
            texts += holes.written + places.written + roundings.written + bevels.written
        }
        return (items, texts)
    }

    /// The arcs of one view: first the circles that are more than half drawn (a shaft with a keyway, seen end on), each size once by its
    /// diameter ("2× Ø20"), the largest first; then the radius of each size of the other arcs, the largest first, with the count when
    /// there are several of one size ("4× R5"). A note stands on a leader from the arc farthest up and to the right (of a circle, from
    /// its longest piece), which runs out from the middle of the arc unless something stands there (see `place`). A note that is
    /// written stands in the way of those after it.
    static func radii(
        of arcs: [CADDrawing.Arc], at point: (SIMD2<Double>) -> SIMD2<Double>, factor: Double, among clearance: Clearance, fits: [Double: String] = [:]
    ) -> (items: [Item], written: [String]) {
        func middle(_ arc: CADDrawing.Arc) -> SIMD2<Double> {
            arc.centre + arc.radius * SIMD2(cos(arc.middle * .pi / 180), sin(arc.middle * .pi / 180))
        }
        func reach(_ arc: CADDrawing.Arc) -> Double { middle(arc).x + middle(arc).y }
        var items: [Item] = []
        var texts: [String] = []
        var clearance = clearance
        func write(_ text: String, on candidates: [Note]) {
            let note = place(candidates, among: clearance)
            clearance.add(note.items)
            items += note.items
            texts.append(text)
        }
        let rings = rings(of: arcs)
        let whole = rings.filter(\.isMajor)
        for thousandths in Set(whole.map { ($0.radius * 1000).rounded() }).sorted(by: >) {
            let same = whole.filter { ($0.radius * 1000).rounded() == thousandths }
            guard let chosen = same.max(by: { reach($0.pieces[0]) < reach($1.pieces[0]) }) else { continue }
            let text = (same.count > 1 ? "\(same.count)× " : "") + diameter(2 * chosen.radius, fits: fits)
            write(text, on: chosen.pieces.flatMap { leaders(for: $0, centre: point(chosen.centre), radius: chosen.radius * factor, text: text) })
        }
        let pieces = rings.filter { !$0.isMajor }.flatMap(\.pieces)
        for thousandths in Set(pieces.map { ($0.radius * 1000).rounded() }).sorted(by: >) {
            let same = pieces.filter { ($0.radius * 1000).rounded() == thousandths }
            // Pieces of one size by the dozen are a pattern, the roots of the teeth of a gear: the radius says nothing there.
            guard same.count < patternCount, let chosen = same.max(by: { reach($0) < reach($1) }) else { continue }
            let text = (same.count > 1 ? "\(same.count)× " : "") + "R" + written(chosen.radius)
            write(text, on: leaders(for: chosen, centre: point(chosen.centre), radius: chosen.radius * factor, text: text))
        }
        return (items, texts)
    }

    /// How many pieces of rounding of one size make a pattern (the roots of the teeth of a gear) that is not given a radius.
    static let patternCount = 24

    /// A diameter as it is written, "Ø20", with the fit that `fits` has for it after it, "Ø20 H7": a fit is for a diameter to half a hundredth
    /// of a millimetre.
    static func diameter(_ across: Double, fits: [Double: String]) -> String {
        let fit = fits.first { abs($0.key - across) < 0.005 }?.value
        return "Ø" + written(across) + (fit.map { " " + $0 } ?? "")
    }

    /// A round hole as a view draws it, in the view's own millimetres.
    typealias Round = (centre: SIMD2<Double>, radius: Double)

    /// The circles a view shows whole.
    static func rounds(of view: CADDrawing.View) -> [Round] {
        view.visible.compactMap { stroke -> Round? in
            if case .circle(let centre, let radius) = stroke { (centre, radius) } else { nil }
        }
    }

    /// What tells holes apart: the same radius to a thousandth of a millimetre and, when a tapped hole has its drill there, the
    /// same thread, and when the hole stops short, the same depth to a thousandth; a cone has its angle in place of a depth.
    struct HoleKind: Hashable {
        let thousandths: Double
        let thread: String?
        let depth: Double?
        let angle: Double?
    }

    /// The holes of a view in groups of one kind, the largest first and for one size the threads before the plain holes, and then the
    /// shallowest first, a hole through last.
    static func kinds(
        of circles: [Round], threads: [CADDrawing.Tapped], bores: [CADDrawing.Bore] = []
    ) -> [(kind: HoleKind, circles: [Round])] {
        func at(_ circle: Round, _ radius: Double, _ centre: SIMD2<Double>) -> Bool {
            abs(radius - circle.radius) < 1e-3 && simd_distance(centre, circle.centre) < 1e-3
        }
        let tagged = circles.map { circle in
            let tapped = threads.first { at(circle, $0.radius, $0.centre) }
            let bored = bores.first { at(circle, $0.radius, $0.centre) }
            func thousandth(_ value: Double) -> Double { (value * 1000).rounded() / 1000 }
            return (
                circle: circle,
                kind: HoleKind(
                    thousandths: (circle.radius * 1000).rounded(), thread: tapped?.thread,
                    depth: bored.flatMap { $0.angle == nil ? thousandth($0.depth) : nil }, angle: bored?.angle.map(thousandth))
            )
        }
        let order = Set(tagged.map(\.kind)).sorted {
            if $0.thousandths != $1.thousandths { return $0.thousandths > $1.thousandths }
            if $0.thread != $1.thread { return ($0.thread ?? "~") < ($1.thread ?? "~") }
            if $0.depth != $1.depth { return ($0.depth ?? .infinity) < ($1.depth ?? .infinity) }
            return ($0.angle ?? .infinity) < ($1.angle ?? .infinity)
        }
        return order.map { kind in (kind, tagged.filter { $0.kind == kind }.map(\.circle)) }
    }

    /// What stands to be located on a view: each bolt circle by its centre, which its line in centre line stands for, and each
    /// other round hole by its own. The radius is how far the centre lines of it reach.
    static func spots(of circles: [Round], threads: [CADDrawing.Tapped], bores: [CADDrawing.Bore] = []) -> [Round] {
        kinds(of: circles, threads: threads, bores: bores).flatMap { group -> [Round] in
            guard let pitch = boltCircle(through: group.circles.map(\.centre)) else { return group.circles }
            return [(pitch.centre, pitch.radius + group.circles[0].radius)]
        }
    }

    /// The round holes of one view: centre lines through each, and the size of each kind once, the largest first, with the count
    /// when there are several of one kind: the diameter, or for the drill of a thread the name of the thread ("M6"), and for a hole
    /// that stops short its depth ("Ø6 ↧10", from the circle seen to the floor). Three holes
    /// or more of one kind at equal angles on one circle have that circle drawn in centre line, and its diameter written after
    /// theirs. `point` and `factor` take the view's millimetres to the paper's. A leader leaves its circle at an angle that runs into
    /// nothing in `clearance` (see `place`), the usual one when nothing stands in the way; a leader written stands in the way of those
    /// after it.
    static func holeSizes(
        _ circles: [Round], threads: [CADDrawing.Tapped], bores: [CADDrawing.Bore] = [], at point: (SIMD2<Double>) -> SIMD2<Double>, factor: Double,
        among clearance: Clearance, fits: [Double: String] = [:]
    ) -> (items: [Item], written: [String]) {
        var items: [Item] = []
        var texts: [String] = []
        var clearance = clearance
        for circle in circles { items += centreLines(at: point(circle.centre), radius: circle.radius * factor) }
        clearance.add(items)
        var annotated: [SIMD2<Double>] = []
        var pitched: [BoltCircle] = []
        for (size, same) in kinds(of: circles, threads: threads, bores: bores) {
            // The one farthest up and to the right: its leader runs out clear of the others.
            guard let chosen = same.max(by: { $0.centre.x + $0.centre.y < $1.centre.x + $1.centre.y }) else { continue }
            let text = (same.count > 1 ? "\(same.count)× " : "") + (size.thread ?? diameter(2 * chosen.radius, fits: fits))
                + (size.angle.map { " ×" + written($0) + "°" } ?? size.depth.map { " ↧" + written($0) } ?? "")
            // Rings round one centre, as a counterbore round its hole, leave at different angles.
            let ring = annotated.filter { simd_distance($0, chosen.centre) < 0.5 }.count
            annotated.append(chosen.centre)
            let angles = directions(nearest: [45.0, -45, 135, -135][ring % 4])
            // Holes at equal angles on one circle: the circle they stand on, in centre line, which the sizes keep off as they do the others.
            // A counterbore and the hole in its floor, or any two sizes, can stand on one circle: that is drawn and sized once.
            let pitch = boltCircle(through: same.map(\.centre)).flatMap { found in
                pitched.contains { simd_distance($0.centre, found.centre) < 1e-3 && abs($0.radius - found.radius) < 1e-3 } ? nil : found
            }
            if let pitch { pitched.append(pitch) }
            let pitchCircle = pitch.map { Item.circle(centre: point($0.centre), radius: $0.radius * factor, .centre) }
            if let pitchCircle {
                items.append(pitchCircle)
                clearance.add([pitchCircle])
            }
            let note = place(leaders(from: point(chosen.centre), radius: chosen.radius * factor, angles: angles, text: text), among: clearance)
            clearance.add(note.items)
            items += note.items
            texts.append(text)
            // The diameter of that circle, after theirs.
            if let pitch {
                let across = "Ø" + written(2 * pitch.radius)
                let note = place(leaders(from: point(pitch.centre), radius: pitch.radius * factor, angles: pitch.gaps(nearest: -45), text: across), among: clearance)
                clearance.add(note.items)
                items += note.items
                texts.append(across)
            }
        }
        return (items, texts)
    }

    /// A size across, under the box `low`…`high`: extension lines, the dimension line with an arrow at each end, the number above.
    static func horizontal(_ low: SIMD2<Double>, _ high: SIMD2<Double>, text: String) -> [Item] {
        let y = low.y - offset
        return [
            .polyline([[low.x, low.y - 1], [low.x, y - 2]], .dimension), .polyline([[high.x, low.y - 1], [high.x, y - 2]], .dimension),
            .polyline([[low.x, y], [high.x, y]], .dimension),
            arrow(at: [low.x, y], toward: [1, 0]), arrow(at: [high.x, y], toward: [-1, 0]),
            .text(text, at: [(low.x + high.x) / 2, y + 1.2], height: textHeight, anchor: .centre),
        ]
    }

    /// How far left of a view a vertical size reaches: its line, the gap to its number, and the number of `figures` characters.
    static func verticalReach(figures: Int) -> Double { offset + numberGap + Double(figures) * 0.8 * textHeight }

    /// A size up and down, left of the box: the number stands left of the line, upright.
    static func vertical(_ low: SIMD2<Double>, _ high: SIMD2<Double>, text: String) -> [Item] {
        let x = low.x - offset
        return [
            .polyline([[low.x - 1, low.y], [x - 2, low.y]], .dimension), .polyline([[low.x - 1, high.y], [x - 2, high.y]], .dimension),
            .polyline([[x, low.y], [x, high.y]], .dimension),
            arrow(at: [x, low.y], toward: [0, 1]), arrow(at: [x, high.y], toward: [0, -1]),
            .text(text, at: [x - numberGap, (low.y + high.y) / 2 - textHeight / 2], height: textHeight, anchor: .right),
        ]
    }

    private static func centreLines(at centre: SIMD2<Double>, radius: Double) -> [Item] {
        let reach = radius + 2
        return [
            .polyline([[centre.x - reach, centre.y], [centre.x + reach, centre.y]], .centre),
            .polyline([[centre.x, centre.y - reach], [centre.x, centre.y + reach]], .centre),
        ]
    }

    /// An open arrowhead, two strokes 30 degrees apart, its tip at `tip` and its tail the way of `direction`.
    static func arrow(at tip: SIMD2<Double>, toward direction: SIMD2<Double>, style: Style = .dimension) -> Item {
        func tail(_ turn: Double) -> SIMD2<Double> {
            let c = cos(turn), s = sin(turn)
            return tip + SIMD2(direction.x * c - direction.y * s, direction.x * s + direction.y * c) * arrowLength
        }
        let spread = 15.0 * .pi / 180
        return .polyline([tail(spread), tip, tail(-spread)], style)
    }
}
