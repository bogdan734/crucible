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
        writesHeights(spots(of: rounds(of: view), threads: view.threads), in: view.bounds) || !steps(of: view).up.isEmpty
    }

    static func writesHeights(_ spots: [Round], in bounds: CADDrawing.Bounds) -> Bool {
        let middle = bounds.low.y + bounds.size.y / 2
        return spots.contains { abs($0.centre.y - middle) > 1e-3 }
    }

    /// Where holes and edges stand, by ordinates from the lower left corner of the view: over the view how far across, right of it
    /// how far up, each number at the end of a line that runs from the hole or the edge, and the corner itself written 0. A hole on
    /// the middle line of the view is left out of that axis, which the centre lines of the part already show; an edge there is not.
    /// Numbers that would run into each other stand at two distances from the view.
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
            var places = spots.filter { abs($0.centre[axis] - view.bounds.low[axis] - middle[axis]) > 1e-3 }
            places += axis == 0 ? steps.across : steps.up
            var nearest: [Int: (distance: Double, spot: Round)] = [:]
            for spot in places {
                let distance = spot.centre[axis] - view.bounds.low[axis]
                let key = Int((distance * 1000).rounded())
                if let kept = nearest[key], kept.spot.centre[other] >= spot.centre[other] { continue }
                nearest[key] = (distance, spot)
            }
            guard !nearest.isEmpty else { continue }
            var stops: [(distance: Double, spot: Round?)] = [(0, nil)]
            for entry in nearest.values.sorted(by: { $0.distance < $1.distance }) { stops.append((entry.distance, entry.spot)) }
            let widest = stops.map { written($0.distance).count }.max() ?? 1
            // The second distance: a number's height over the first across, a number's width and a gap beyond it for the heights.
            let step = axis == 0 ? textHeight + 1.2 : Double(widest) * 0.8 * textHeight + 2
            var ends = [-Double.infinity, -Double.infinity]
            for stop in stops {
                let text = written(stop.distance)
                let along = view.low[axis] + stop.distance * factor
                let size = axis == 0 ? Double(text.count) * 0.8 * textHeight : textHeight
                let level = ends[0] <= along - size / 2 - 0.5 ? 0 : 1
                ends[level] = along + size / 2 + 0.5
                let finish = view.high[other] + ordinateRun + Double(level) * step
                var begin = view.high[other] + 1
                if let spot = stop.spot { begin = view.point(spot.centre)[other] + spot.radius * factor + 3 }
                if axis == 0 {
                    if begin < finish { items.append(.polyline([[along, begin], [along, finish]], .dimension)) }
                    items.append(.text(text, at: [along, finish + 1.2], height: textHeight, anchor: .centre))
                } else {
                    if begin < finish { items.append(.polyline([[begin, along], [finish, along]], .dimension)) }
                    items.append(.text(text, at: [finish + 1.5, along - textHeight / 2], height: textHeight, anchor: .left))
                }
                texts.append(text)
            }
        }
        return (items, texts)
    }
}
