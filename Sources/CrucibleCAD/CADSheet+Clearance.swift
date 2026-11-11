import Foundation
import simd

extension CADSheet {
    /// A box on the paper, its sides across and up.
    struct Box: Equatable {
        var low: SIMD2<Double>
        var high: SIMD2<Double>

        init(low: SIMD2<Double>, high: SIMD2<Double>) {
            self.low = low
            self.high = high
        }

        /// The box of a text as the sheet carries it: standing on its baseline, a capital about 0.8 of its height wide.
        init(of text: String, at point: SIMD2<Double>, height: Double, anchor: Anchor) {
            let width = Double(text.count) * 0.8 * height
            let left: Double
            switch anchor {
            case .left: left = point.x
            case .centre: left = point.x - width / 2
            case .right: left = point.x - width
            }
            self.init(low: [left, point.y], high: [left + width, point.y + height])
        }

        func inflated(by margin: Double) -> Box { Box(low: low - margin, high: high + margin) }

        func overlaps(_ other: Box) -> Bool { low.x < other.high.x && other.low.x < high.x && low.y < other.high.y && other.low.y < high.y }

        func contains(_ point: SIMD2<Double>) -> Bool { point.x >= low.x && point.x <= high.x && point.y >= low.y && point.y <= high.y }

        /// Whether the segment from `from` to `to` has a point in the box.
        func crosses(_ from: SIMD2<Double>, _ to: SIMD2<Double>) -> Bool {
            if contains(from) || contains(to) { return true }
            let corners: [SIMD2<Double>] = [low, [high.x, low.y], high, [low.x, high.y]]
            return corners.indices.contains { CADSheet.crossing(from, to, corners[$0], corners[($0 + 1) % 4]) }
        }
    }

    /// Whether the segment `p`…`q` crosses the segment `a`…`b`. Parallel segments, and ones that only run on into each other past an
    /// end, do not.
    static func crossing(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool {
        func side(_ origin: SIMD2<Double>, _ to: SIMD2<Double>, _ point: SIMD2<Double>) -> Double {
            (to.x - origin.x) * (point.y - origin.y) - (to.y - origin.y) * (point.x - origin.x)
        }
        return (side(p, q, a) > 0) != (side(p, q, b) > 0) && (side(a, b, p) > 0) != (side(a, b, q) > 0)
    }

    /// How far apart the segments `p`…`q` and `a`…`b` are: nothing where they cross, touch or run along each other.
    static func gap(_ p: SIMD2<Double>, _ q: SIMD2<Double>, _ a: SIMD2<Double>, _ b: SIMD2<Double>) -> Double {
        func distance(_ point: SIMD2<Double>, toSegment from: SIMD2<Double>, _ to: SIMD2<Double>) -> Double {
            let along = to - from
            let square = simd_dot(along, along)
            let foot = square > 0 ? min(max(simd_dot(point - from, along) / square, 0), 1) : 0
            return simd_distance(point, from + along * foot)
        }
        if crossing(p, q, a, b) { return 0 }
        return min(distance(p, toSegment: a, b), distance(q, toSegment: a, b), distance(a, toSegment: p, q), distance(b, toSegment: p, q))
    }

    /// Whether the segment `p`…`q` runs along the segment `a…b` rather than across it: within 15 degrees of its direction.
    static func lying(_ p: SIMD2<Double>, _ q: SIMD2<Double>, along a: SIMD2<Double>, _ b: SIMD2<Double>) -> Bool {
        let first = q - p, second = b - a
        return abs(first.x * second.y - first.y * second.x) <= slant * simd_length(first) * simd_length(second)
    }

    private static let slant = sin(15.0 * .pi / 180)

    /// What a note has to keep clear of: the lines of the part and the sizes, which it would be read as a part of, the centre lines, and
    /// the texts already written. Hatching is left out: a note across that is no worse than the drawing is.
    struct Clearance {
        private typealias Stroke = (from: SIMD2<Double>, to: SIMD2<Double>)

        /// One line, or one circle, as it was drawn: what a note meets once, however many strokes of it are near.
        private struct Path {
            var strokes: [Stroke]
            var box: Box

            init(_ points: [SIMD2<Double>]) {
                strokes = zip(points, points.dropFirst()).map { (from: $0, to: $1) }
                box = Box(low: points.reduce(points[0], simd_min), high: points.reduce(points[0], simd_max))
            }
        }

        private var lines: [Path] = []
        private var axes: [Path] = []
        private var texts: [Box] = []
        /// Places a note may not stand on besides the title block: the list of parts.
        private let reserved: [Box]
        /// The paper the notes stand on: A4 unless told.
        private let paper: Paper

        init(_ items: [Item] = [], reserved: [Box] = [], on paper: Paper = .a4) {
            self.reserved = reserved
            self.paper = paper
            add(items)
        }

        mutating func add(_ items: [Item]) {
            for item in items {
                switch item {
                case .polyline(let points, let style):
                    add(points, style)
                case .circle(let centre, let radius, let style):
                    // The corners stand half a side off the quadrants, so that a leader at 45 or 90 degrees crosses the middle of a side
                    // and not a corner.
                    add(
                        (0...Self.corners).map { index -> SIMD2<Double> in
                            let angle = (Double(index) + 0.5) * 2 * .pi / Double(Self.corners)
                            return centre + radius * SIMD2(cos(angle), sin(angle))
                        }, style)
                case .text(let text, let at, let height, let anchor):
                    texts.append(Box(of: text, at: at, height: height, anchor: anchor))
                }
            }
        }

        private mutating func add(_ points: [SIMD2<Double>], _ style: Style) {
            guard points.count > 1 else { return }
            switch style {
            case .visible, .smooth, .hidden, .dimension, .bend, .cutting: lines.append(Path(points))
            case .centre: axes.append(Path(points))
            case .frame, .title, .hatch: break
            }
        }

        /// What a note costs where it stands, nothing when it keeps clear of everything. Each line it meets counts once. A leader across a
        /// line costs little (the arrow and the shoulder still read); one that runs along a line or lies near it at a slant of less than 15
        /// degrees, a good deal more (the two are read as one); a text over a line or over another text most (it cannot be read); a centre
        /// line costs a little where it is written over or run along, and nothing where it is crossed; and a note off the room it has costs
        /// more than all of these. The first stretch of the leader, where the arrow stands on the stroke it points at, is not looked at.
        func cost(of note: Note) -> Int {
            var line = note.line
            if line.count > 1, simd_distance(line[0], line[1]) > Self.tip {
                line[0] += simd_normalize(line[1] - line[0]) * Self.tip
            }
            let leaders = Array(zip(line, line.dropFirst()))
            let reach = note.text.inflated(by: Self.margin)
            // Only what stands near the note can matter.
            let corners = line + [reach.low, reach.high]
            let area = Box(low: corners.reduce(corners[0], simd_min), high: corners.reduce(corners[0], simd_max)).inflated(by: Self.margin)

            func near(_ leader: (SIMD2<Double>, SIMD2<Double>), _ stroke: Stroke) -> Bool {
                CADSheet.gap(leader.0, leader.1, stroke.from, stroke.to) < Self.margin
            }
            func lies(_ leader: (SIMD2<Double>, SIMD2<Double>), _ stroke: Stroke) -> Bool {
                CADSheet.lying(leader.0, leader.1, along: stroke.from, stroke.to)
            }

            var cost = fits(note) ? 0 : Self.outside
            for path in lines where path.box.overlaps(area) {
                if path.strokes.contains(where: { reach.crosses($0.from, $0.to) }) { cost += Self.overText }
                for leader in leaders {
                    let meeting = path.strokes.filter { near(leader, $0) }
                    if meeting.contains(where: { lies(leader, $0) }) { cost += Self.along } else if !meeting.isEmpty { cost += Self.across }
                }
            }
            for path in axes where path.box.overlaps(area) {
                if path.strokes.contains(where: { reach.crosses($0.from, $0.to) }) { cost += Self.onAxis }
                if leaders.contains(where: { leader in path.strokes.contains { near(leader, $0) && lies(leader, $0) } }) { cost += Self.onAxis }
            }
            for text in texts {
                if reach.overlaps(text) || leaders.contains(where: { text.crosses($0.0, $0.1) }) { cost += Self.overText }
            }
            return cost
        }

        private static let across = 1, onAxis = 2, along = 4, overText = 10, outside = 1000
        /// A circle is taken as a polygon of this many sides, which lie 0.04 mm within a circle 30 mm in radius: well inside `margin`.
        private static let corners = 64
        /// How far from its tip the line of a note is looked at, in mm.
        private static let tip = 0.8
        /// How near a line may come to a note before it counts as in the way, in mm.
        private static let margin = 0.4

        /// Whether a note stands inside the frame and off the title block and the list of parts.
        private func fits(_ note: Note) -> Bool {
            let inner = Box(low: paper.frameBox.low + 2, high: paper.frameBox.high - 2)
            let blocks = ([Box(low: paper.titleBlock.low, high: paper.titleBlock.high)] + reserved).map { $0.inflated(by: 1) }
            let inside = note.line.allSatisfy(inner.contains) && inner.contains(note.text.low) && inner.contains(note.text.high)
            return inside && !blocks.contains { block in note.text.overlaps(block) || note.line.contains(where: block.contains) }
        }
    }
}
