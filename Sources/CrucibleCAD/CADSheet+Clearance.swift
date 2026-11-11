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

    /// What a note has to keep clear of: the lines of the part and the sizes, which it would be read as a part of, and the texts already
    /// written. Hatching and centre lines are left out: a note across those is no worse than the drawing is.
    struct Clearance {
        private var segments: [(from: SIMD2<Double>, to: SIMD2<Double>)] = []
        private var texts: [Box] = []

        init(_ items: [Item] = []) { add(items) }

        private static func blocks(_ style: Style) -> Bool {
            switch style {
            case .visible, .smooth, .hidden, .dimension, .bend, .cutting: true
            case .frame, .title, .centre, .hatch: false
            }
        }

        mutating func add(_ items: [Item]) {
            for item in items {
                switch item {
                case .polyline(let points, let style) where Self.blocks(style):
                    for (from, to) in zip(points, points.dropFirst()) { segments.append((from, to)) }
                case .circle(let centre, let radius, let style) where Self.blocks(style):
                    let ring = (0...Self.corners).map { index -> SIMD2<Double> in
                        let angle = Double(index) * 2 * .pi / Double(Self.corners)
                        return centre + radius * SIMD2(cos(angle), sin(angle))
                    }
                    for (from, to) in zip(ring, ring.dropFirst()) { segments.append((from, to)) }
                case .text(let text, let at, let height, let anchor):
                    texts.append(Box(of: text, at: at, height: height, anchor: anchor))
                default: break
                }
            }
        }

        /// How many of the lines and texts the note runs into or lies along (nearer than `margin`, where the two would be read as one), a
        /// great many when it leaves the room it has. The first stretch of its line, where the arrow stands on the stroke it points at, is
        /// not counted.
        func hits(_ note: Note) -> Int {
            var count = Self.fits(note) ? 0 : 1000
            var line = note.line
            if line.count > 1, simd_distance(line[0], line[1]) > Self.tip {
                line[0] += simd_normalize(line[1] - line[0]) * Self.tip
            }
            let reach = note.text.inflated(by: Self.margin)
            for segment in segments {
                if zip(line, line.dropFirst()).contains(where: { CADSheet.gap($0, $1, segment.from, segment.to) < Self.margin }) || reach.crosses(segment.from, segment.to) {
                    count += 1
                }
            }
            for text in texts {
                if reach.overlaps(text) || zip(line, line.dropFirst()).contains(where: { text.crosses($0, $1) }) { count += 1 }
            }
            return count
        }

        /// A circle is taken as a polygon of this many sides, which lie 0.04 mm within a circle 30 mm in radius: well inside `margin`.
        private static let corners = 64
        /// How far from its tip the line of a note is looked at, in mm.
        private static let tip = 0.8
        /// How near a line may come to a note before it counts as in the way, in mm.
        private static let margin = 0.4

        /// Whether a note stands inside the frame and off the title block.
        private static func fits(_ note: Note) -> Bool {
            let inner = Box(low: CADSheet.frameBox.low + 2, high: CADSheet.frameBox.high - 2)
            let block = Box(low: CADSheet.titleBlock.low, high: CADSheet.titleBlock.high).inflated(by: 1)
            let inside = note.line.allSatisfy(inner.contains) && inner.contains(note.text.low) && inner.contains(note.text.high)
            return inside && !note.text.overlaps(block) && !note.line.contains(where: block.contains)
        }
    }
}
