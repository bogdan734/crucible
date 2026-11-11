import Foundation
import simd

extension CADSheet {
    /// Room right of the last column for the numbers of the heights of holes: a number of five figures and the line to it.
    static let ordinateRoom = 19.0
    /// How far past the box of a view the line of an ordinate runs.
    private static let ordinateRun = 3.0

    /// Whether `view` has a place whose height above the lower edge is written: a hole that is not on the middle line, or an edge
    /// parallel to the sides.
    static func writesHeights(_ view: CADDrawing.View) -> Bool {
        writesHeights(spots(of: rounds(of: view), threads: view.threads, bores: view.bores), in: view.bounds) || !steps(of: view).up.isEmpty
    }

    static func writesHeights(_ spots: [Round], in bounds: CADDrawing.Bounds) -> Bool {
        let middle = bounds.low.y + bounds.size.y / 2
        return spots.contains { abs($0.centre.y - middle) > 1e-3 }
    }

    /// Where holes and edges stand, by ordinates from the lower left corner of the view: over the view how far across, right of it
    /// how far up, each number at the end of a line that runs from the hole or the edge, and the corner itself written 0. A hole on
    /// the middle line of the view is left out of that axis, which the centre lines of the part already show; an edge there is not.
    /// Numbers that would run into each other lean away from their lines or stand at a second distance from the view (`arrange`); an
    /// edge that cannot be kept clear of the others is not written.
    static func ordinates(
        of spots: [Round], steps: (across: [Round], up: [Round]) = ([], []), in view: Placed
    ) -> (items: [Item], written: [String]) {
        let factor = view.scale.factor
        let middle = view.bounds.size / 2
        var items: [Item] = []
        var texts: [String] = []
        for axis in 0..<2 {
            let other = 1 - axis
            // Each distance once, from the hole nearest the end the lines run to: its line is the shortest, and crosses no other
            // hole at that distance.
            var places = spots.filter { abs($0.centre[axis] - view.bounds.low[axis] - middle[axis]) > 1e-3 }.map { (spot: $0, essential: true) }
            places += (axis == 0 ? steps.across : steps.up).map { (spot: $0, essential: false) }
            var nearest: [Int: (distance: Double, spot: Round, essential: Bool)] = [:]
            for place in places {
                let distance = place.spot.centre[axis] - view.bounds.low[axis]
                let key = Int((distance * 1000).rounded())
                let essential = place.essential || nearest[key]?.essential == true
                if let kept = nearest[key], kept.spot.centre[other] >= place.spot.centre[other] {
                    nearest[key] = (kept.distance, kept.spot, essential)
                } else {
                    nearest[key] = (distance, place.spot, essential)
                }
            }
            guard !nearest.isEmpty else { continue }
            var stops: [(distance: Double, spot: Round?, essential: Bool)] = [(0, nil, true)]
            for entry in nearest.values.sorted(by: { $0.distance < $1.distance }) { stops.append((entry.distance, entry.spot, entry.essential)) }
            let widest = stops.map { written($0.distance).count }.max() ?? 1
            // The second distance: a number's height over the first across, a number's width and a gap beyond it for the heights.
            let step = axis == 0 ? textHeight + 1.2 : Double(widest) * 0.8 * textHeight + 2
            let labels = stops.map {
                OrdinateLabel(
                    at: view.low[axis] + $0.distance * factor, extent: axis == 0 ? Double(written($0.distance).count) * 0.8 * textHeight : textHeight,
                    essential: $0.essential)
            }
            let levels = Self.levels(axis: axis, view: view, step: step, widest: widest)
            // The marks of a cut stand where the numbers do: over the view at the end of a line that runs up it, right of it at the end of a
            // line across. A number keeps off them, and so does the line that runs out to one on a higher level.
            let blocked = view.markBoxes().compactMap { box -> OrdinateLabel? in
                if axis == 0 {
                    let stands = box.high.y > view.high.y && box.low.y < view.high.y + ordinateRun + 1.2 + textHeight
                    return stands ? OrdinateLabel(at: (box.low.x + box.high.x) / 2, extent: box.high.x - box.low.x, essential: true) : nil
                }
                let stands = box.high.x > view.high.x && box.low.x < view.high.x + ordinateRun + 1.5 + Double(widest) * 0.8 * textHeight
                return stands ? OrdinateLabel(at: (box.low.y + box.high.y) / 2, extent: box.high.y - box.low.y, essential: true) : nil
            }
            for (index, slot) in arrange(labels, levels: levels, blocked: blocked).enumerated() {
                guard let slot else { continue }
                let (stop, label) = (stops[index], labels[index])
                let text = written(stop.distance)
                let finish = view.high[other] + ordinateRun + Double(slot.level) * step
                var begin = view.high[other] + 1
                if let spot = stop.spot { begin = view.point(spot.centre)[other] + spot.radius * factor + 3 }
                // The stretch of the axis the number covers: it stands over its line, or ends at it, or starts at it.
                let covers = reach(of: label, slot.side)
                if axis == 0 {
                    if begin < finish { items.append(.polyline([[label.at, begin], [label.at, finish]], .dimension)) }
                    switch slot.side {
                    case .over: items.append(.text(text, at: [label.at, finish + 1.2], height: textHeight, anchor: .centre))
                    case .low: items.append(.text(text, at: [covers.high, finish + 1.2], height: textHeight, anchor: .right))
                    case .high: items.append(.text(text, at: [covers.low, finish + 1.2], height: textHeight, anchor: .left))
                    }
                } else {
                    if begin < finish { items.append(.polyline([[begin, label.at], [finish, label.at]], .dimension)) }
                    items.append(.text(text, at: [finish + 1.5, covers.low], height: textHeight, anchor: .left))
                }
                texts.append(text)
            }
        }
        return (items, texts)
    }

    /// How many distances from the view the numbers of an axis may stand at: a second one only where it stays in the room there is, inside
    /// the frame above the view, and in the room kept right of it.
    static func levels(axis: Int, view: Placed, step: Double, widest: Int) -> Int {
        if axis == 0 { return view.high.y + ordinateRun + 1.2 + textHeight + step <= view.paper.frameBox.high.y - 2 ? 2 : 1 }
        return ordinateRun + step + 1.5 + Double(widest) * 0.8 * textHeight <= ordinateRoom ? 2 : 1
    }
}
