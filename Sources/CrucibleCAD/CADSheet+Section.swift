import Foundation
import simd

extension CADSheet {
    /// How far apart the lines of a hatch are, across, on paper.
    static let hatchSpacing = 3.0
    /// The name of the section and the letter at each end of its cutting line: one section to a drawing.
    static let sectionLetter = "A"
    static let sectionName = "A–A"
    static let sectionLetterHeight = 5.0
    /// A mark of the cutting line stands this far clear of the view, runs outward the length of a stroke, and ends in a shaft that
    /// points the way the section is looked at.
    fileprivate static let markGap = 1.0
    fileprivate static let markStroke = 2.5
    fileprivate static let markShaft = 5.0

    /// The lines that hatch the inside of `loops`, from the left end of each to the right: at 45 degrees, `spacing` apart across.
    /// A point is inside by the even-odd rule, so a loop inside another is a hole and stays clear.
    static func hatching(_ loops: [[SIMD2<Double>]], spacing: Double) -> [(from: SIMD2<Double>, to: SIMD2<Double>)] {
        let offsets = loops.flatMap { $0 }.map { $0.x - $0.y }
        guard let low = offsets.min(), let high = offsets.max() else { return [] }
        // On a line of the hatch x - y is one number, and from one line to the next it changes by spacing × √2. The lines stand
        // half a step off the multiples, so that none runs along the corner of a square part.
        let step = spacing * 2.0.squareRoot()
        var lines: [(from: SIMD2<Double>, to: SIMD2<Double>)] = []
        for index in Int((low / step).rounded(.down))...Int((high / step).rounded(.up)) {
            let offset = (Double(index) + 0.5) * step
            var crossings: [SIMD2<Double>] = []
            for loop in loops {
                for (start, end) in zip(loop, loop.dropFirst() + loop.prefix(1)) {
                    let before = start.x - start.y - offset, after = end.x - end.y - offset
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
}

extension CADSheet.Placed {
    /// What a section adds to its view: the hatch on the face it cuts, and the name of the section above the view.
    func sectionItems() -> [CADSheet.Item] {
        guard let cut = view.cut else { return [] }
        let hatch = CADSheet.hatching(cut.loops.map { $0.map(point) }, spacing: CADSheet.hatchSpacing)
        return hatch.map { CADSheet.Item.polyline([$0.from, $0.to], .hatch) } + [
            .text(CADSheet.sectionName, at: [(low.x + high.x) / 2, high.y + 3], height: CADSheet.sectionLetterHeight, anchor: .centre)
        ]
    }

    /// The marks that show, in a view that looks along the plane of a section, where it was cut: at each end of the line across the
    /// part a thick stroke outside the view, a shaft at its outer end that points the way the section is looked at, the head of that
    /// arrow, and the letter of the section beyond it.
    func cutMarks() -> [CADSheet.Item] {
        guard let line = view.cutLine else { return [] }
        let ends = (from: point(line.from), to: point(line.to))
        let along = simd_normalize(ends.to - ends.from)
        let height = CADSheet.sectionLetterHeight
        return [(ends.from, -along), (ends.to, along)].flatMap { end, outward -> [CADSheet.Item] in
            let inner = end + outward * CADSheet.markGap
            let outer = inner + outward * CADSheet.markStroke
            let tip = outer + line.look * CADSheet.markShaft
            let letter = tip + line.look * (2 + height / 2)
            return [
                .polyline([inner, outer, tip], .cutting), CADSheet.arrow(at: tip, toward: -line.look, style: .cutting),
                .text(CADSheet.sectionLetter, at: [letter.x, letter.y - height / 2], height: height, anchor: .centre),
            ]
        }
    }
}
