import Foundation
import simd

extension CADSheet {
    /// How far apart the lines of a hatch are, across, on paper.
    static let hatchSpacing = 3.0
    /// The ways the cut faces of parts are hatched, in the order they are handed out: at 45 degrees, rising or falling to the right,
    /// then both again at half the spacing. ISO 128-50 has parts that meet hatched by direction or by spacing, so that the line
    /// between them can be told.
    static let hatchStyles: [(rising: Bool, spacing: Double)] = [
        (true, hatchSpacing), (false, hatchSpacing), (true, hatchSpacing / 2), (false, hatchSpacing / 2),
    ]
    /// Cut faces that come closer than this on paper, in mm, are parts that meet: a bolt in its hole is a hairline from the plate.
    static let hatchMeeting = 1.0
    /// The finest spacing a hatch is drawn at, on paper in mm: lines closer than this run together.
    static let hatchLeast = 0.7
    /// The name of the section and the letter at each end of its cutting line: one section to a drawing.
    static let sectionLetter = "A"
    static let sectionName = "A–A"
    static let sectionLetterHeight = 5.0
    /// A mark of the cutting line stands this far clear of the view, runs outward the length of a stroke, and ends in a shaft that
    /// points the way the section is looked at.
    fileprivate static let markGap = 1.0
    fileprivate static let markStroke = 2.5
    fileprivate static let markShaft = 5.0

    /// The lines that hatch the inside of `loops`, from the left end of each to the right: at 45 degrees, rising or falling, `spacing`
    /// apart across. A point is inside by the even-odd rule, so a loop inside another is a hole and stays clear.
    static func hatching(_ loops: [[SIMD2<Double>]], spacing: Double, rising: Bool = true) -> [(from: SIMD2<Double>, to: SIMD2<Double>)] {
        // On a line of the hatch x - y (x + y, falling) is one number, and from one line to the next it changes by spacing × √2.
        func across(_ point: SIMD2<Double>) -> Double { rising ? point.x - point.y : point.x + point.y }
        let offsets = loops.flatMap { $0 }.map(across)
        guard let low = offsets.min(), let high = offsets.max() else { return [] }
        // The lines stand half a step off the multiples, so that none runs along the corner of a square part.
        let step = spacing * 2.0.squareRoot()
        var lines: [(from: SIMD2<Double>, to: SIMD2<Double>)] = []
        for index in Int((low / step).rounded(.down))...Int((high / step).rounded(.up)) {
            let offset = (Double(index) + 0.5) * step
            var crossings: [SIMD2<Double>] = []
            for loop in loops {
                for (start, end) in zip(loop, loop.dropFirst() + loop.prefix(1)) {
                    let before = across(start) - offset, after = across(end) - offset
                    // A side that has one end on each side of the line, a corner exactly on it counting as one side.
                    guard (before < 0) != (after < 0) else { continue }
                    crossings.append(start + (end - start) * (before / (before - after)))
                }
            }
            crossings.sort { $0.x < $1.x }
            // From the first crossing in to the second is material, from the second to the third is not.
            for first in stride(from: 0, to: crossings.count - 1, by: 2) where crossings[first + 1].x - crossings[first].x > 0.05 {
                lines.append((crossings[first], crossings[first + 1]))
            }
        }
        return lines
    }

    /// The lines that hatch the cut face of one part, `loops` all its outlines: face by face, each at `spacing` or, when it is so small
    /// that fewer than three lines would cross it, finer, so that three do, down to `hatchLeast` (ISO 128-50 has the spacing go with
    /// the size of the area). A face too small for any line at that is left bare.
    static func hatching(facesOf loops: [[SIMD2<Double>]], spacing: Double, rising: Bool) -> [(from: SIMD2<Double>, to: SIMD2<Double>)] {
        faces(of: loops).flatMap { face in
            let across = face.flatMap { $0 }.map { rising ? $0.x - $0.y : $0.x + $0.y }
            let size = (across.max() ?? 0) - (across.min() ?? 0)
            return hatching(face, spacing: min(spacing, max(hatchLeast, size / (3 * 2.0.squareRoot()))), rising: rising)
        }
    }

    /// `loops` as faces: each loop that no other holds, with the loops directly inside it, its holes. Loops of one part do not cross.
    static func faces(of loops: [[SIMD2<Double>]]) -> [[[SIMD2<Double>]]] {
        func holds(_ outer: [SIMD2<Double>], _ inner: [SIMD2<Double>]) -> Bool {
            guard let point = inner.first else { return false }
            var inside = false
            for (a, b) in zip(outer, outer.dropFirst() + outer.prefix(1)) where (a.y > point.y) != (b.y > point.y) {
                if point.x < a.x + (point.y - a.y) / (b.y - a.y) * (b.x - a.x) { inside.toggle() }
            }
            return inside
        }
        let depth = loops.indices.map { inner in loops.indices.filter { $0 != inner && holds(loops[$0], loops[inner]) }.count }
        return loops.indices.filter { depth[$0].isMultiple(of: 2) }.map { outer in
            [loops[outer]] + loops.indices.filter { depth[$0] == depth[outer] + 1 && holds(loops[outer], loops[$0]) }.map { loops[$0] }
        }
    }

    /// How each part's cut face is hatched, as an index into `hatchStyles`: the first that no part meeting it has, the parts taken in
    /// order. `loops` are on paper and `owners` says which part each is of.
    static func hatchStyleNumbers(of loops: [[SIMD2<Double>]], owners: [Int]) -> [Int: Int] {
        let parts = Set(owners).sorted()
        let outlines = Dictionary(uniqueKeysWithValues: parts.map { part in (part, zip(loops, owners).filter { $0.1 == part }.map(\.0)) })
        var styles: [Int: Int] = [:]
        for part in parts {
            let taken = Set(parts.filter { $0 < part && meet(outlines[$0]!, outlines[part]!) }.compactMap { styles[$0] })
            styles[part] = hatchStyles.indices.first { !taken.contains($0) } ?? part % hatchStyles.count
        }
        return styles
    }

    /// Whether the outlines `a` and `b` come within `hatchMeeting` of each other.
    private static func meet(_ a: [[SIMD2<Double>]], _ b: [[SIMD2<Double>]]) -> Bool {
        func sides(_ loops: [[SIMD2<Double>]]) -> [(SIMD2<Double>, SIMD2<Double>)] {
            loops.flatMap { loop in Array(zip(loop, loop.dropFirst() + loop.prefix(1))) }
        }
        let (first, second) = (sides(a), sides(b))
        func box(_ sides: [(SIMD2<Double>, SIMD2<Double>)]) -> (low: SIMD2<Double>, high: SIMD2<Double>) {
            let points = sides.flatMap { [$0.0, $0.1] }
            return (points.reduce(SIMD2(.infinity, .infinity), simd_min), points.reduce(SIMD2(-.infinity, -.infinity), simd_max))
        }
        let (one, other) = (box(first), box(second))
        guard all(one.low .<= other.high + hatchMeeting) && all(other.low .<= one.high + hatchMeeting) else { return false }
        return first.contains { p in second.contains { gap(p.0, p.1, $0.0, $0.1) < hatchMeeting } }
    }
}

extension CADSheet.Placed {
    /// What a section adds to its view: the hatch on the face it cuts, and the name of the section above the view.
    func sectionItems() -> [CADSheet.Item] {
        guard let cut = view.cut else { return [] }
        let loops = cut.loops.map { $0.map(point) }
        let styles = CADSheet.hatchStyleNumbers(of: loops, owners: cut.owners)
        let hatch = styles.sorted { $0.key < $1.key }.flatMap { part, style -> [CADSheet.Item] in
            let own = zip(loops, cut.owners).filter { $0.1 == part }.map(\.0)
            let way = CADSheet.hatchStyles[style]
            return CADSheet.hatching(facesOf: own, spacing: way.spacing, rising: way.rising).map { .polyline([$0.from, $0.to], .hatch) }
        }
        return hatch + [
            .text(CADSheet.sectionName, at: [(low.x + high.x) / 2, high.y + 3], height: CADSheet.sectionLetterHeight, anchor: .centre)
        ]
    }

    /// The marks that show, in a view that looks along the plane of a section, where it was cut: at each end of the line across the
    /// part a thick stroke outside the view, a shaft at its outer end that points the way the section is looked at, the head of that
    /// arrow, and the letter of the section beyond it.
    func cutMarks() -> [CADSheet.Item] {
        let height = CADSheet.sectionLetterHeight
        guard let line = view.cutLine else { return [] }
        return markPlaces().flatMap { place -> [CADSheet.Item] in
            [
                .polyline([place.inner, place.outer, place.tip], .cutting), CADSheet.arrow(at: place.tip, toward: -line.look, style: .cutting),
                .text(CADSheet.sectionLetter, at: [place.letter.x, place.letter.y - height / 2], height: height, anchor: .centre),
            ]
        }
    }

    /// The room the head of the arrow and the letter of each mark of the cut take on the paper, a little wider than they are: what the
    /// numbers of the ordinates keep clear of. The thin stroke and shaft before them may be crossed by a line.
    func markBoxes() -> [CADSheet.Box] {
        let height = CADSheet.sectionLetterHeight
        guard let look = view.cutLine?.look else { return [] }
        return markPlaces().map { place in
            let letter = CADSheet.Box(of: CADSheet.sectionLetter, at: [place.letter.x, place.letter.y - height / 2], height: height, anchor: .centre)
            let corners = [place.tip - look * CADSheet.arrowLength, place.tip, letter.low, letter.high]
            return CADSheet.Box(low: corners.reduce(corners[0], simd_min) - 0.5, high: corners.reduce(corners[0], simd_max) + 0.5)
        }
    }

    /// Where the mark at each end of the cutting line stands: its stroke from `inner` to `outer`, its shaft on to `tip`, its letter.
    private func markPlaces() -> [(inner: SIMD2<Double>, outer: SIMD2<Double>, tip: SIMD2<Double>, letter: SIMD2<Double>)] {
        guard let line = view.cutLine else { return [] }
        let ends = (from: point(line.from), to: point(line.to))
        let along = simd_normalize(ends.to - ends.from)
        return [(ends.from, -along), (ends.to, along)].map { end, outward in
            let inner = end + outward * CADSheet.markGap
            let outer = inner + outward * CADSheet.markStroke
            let tip = outer + line.look * CADSheet.markShaft
            return (inner, outer, tip, tip + line.look * (2 + CADSheet.sectionLetterHeight / 2))
        }
    }
}
