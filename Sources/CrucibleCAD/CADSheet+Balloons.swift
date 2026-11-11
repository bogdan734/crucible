import Foundation
import simd

extension CADSheet {
    /// The radius of the circle a number stands in: capitals are 3.5 mm tall, so two digits fit.
    static let balloonRadius = 3.5
    /// The dot at the end of a leader that stands on a part, as a circle.
    private static let balloonDot = 0.6
    /// The ways a leader is tried from the point it starts at: this many, evenly turned.
    private static let balloonWays = 24
    /// How far from that point the middle of the circle is tried, in mm, from a leader of 2 mm; the shortest that runs into nothing wins.
    private static let balloonReaches = Array(stride(from: balloonRadius + 2, through: 30.0, by: 3.0))

    /// The balloons of the isometric view, in the order of its anchors: for each line of the bill up to `lines` that the view shows, a
    /// circle with its number and a leader to a point of a part on that line. Which of the points and which way is the cheapest by the
    /// rules of `Clearance` (a balloon stands clear of the lines, the texts and the balloons before it, and a leader crosses as little
    /// as it can; of two equal places the nearer wins). A balloon stands in the margin round the view, or in a clear place of the view.
    static func balloons(of view: Placed, upTo lines: Int, among clearance: Clearance) -> [Item] {
        var clearance = clearance
        let reach = balloonRadius, margin = view.margin
        let room = Box(low: view.low - SIMD2(margin, margin + isoCaption), high: view.high + SIMD2(margin, margin))
        var items: [Item] = []
        for anchor in view.view.anchors where anchor.item <= lines {
            var best: (cost: Int, reach: Double, from: SIMD2<Double>, centre: SIMD2<Double>)?
            for point in anchor.points {
                let from = view.point(point)
                for way in 0..<balloonWays {
                    let angle = 2 * Double.pi * Double(way) / Double(balloonWays)
                    let direction = SIMD2(cos(angle), sin(angle))
                    for distance in balloonReaches {
                        let centre = from + direction * distance
                        guard centre.x - reach >= room.low.x, centre.y - reach >= room.low.y, centre.x + reach <= room.high.x, centre.y + reach <= room.high.y
                        else { continue }
                        let note = Note(items: [], line: [from, centre - direction * reach], text: Box(low: centre - reach, high: centre + reach))
                        let cost = clearance.cost(of: note)
                        if best == nil || (cost, distance) < (best!.cost, best!.reach) { best = (cost, distance, from, centre) }
                    }
                }
            }
            guard let best else { continue }
            let balloon = balloon(anchor.item, from: best.from, centre: best.centre)
            clearance.add(balloon)
            items += balloon
        }
        return items
    }

    /// One balloon: the circle, the number in it, and the leader from the point `from` to the circle, with a dot where it starts.
    private static func balloon(_ number: Int, from: SIMD2<Double>, centre: SIMD2<Double>) -> [Item] {
        let direction = simd_normalize(centre - from)
        return [
            .circle(centre: centre, radius: balloonRadius, .dimension),
            .text(String(number), at: [centre.x, centre.y - textHeight / 2], height: textHeight, anchor: .centre),
            .polyline([from, centre - direction * balloonRadius], .dimension),
            .circle(centre: from, radius: balloonDot, .dimension),
        ]
    }
}
