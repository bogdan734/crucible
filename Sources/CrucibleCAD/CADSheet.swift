import Foundation
import simd

public enum CADSheetError: Error, Equatable, CustomStringConvertible {
    case doesNotFit(CADSheet.Paper)
    case blankDoesNotFit
    case pdfFailed
    case imageFailed

    public var description: String {
        switch self {
        case .doesNotFit(let paper):
            "the views of this part do not fit a sheet of \(CADSheet.written(paper.size.x)) × \(CADSheet.written(paper.size.y)) mm, even at 1:1000"
        case .blankDoesNotFit: "the flat pattern of this part does not fit a sheet of 297 × 210 mm, even at 1:1000"
        case .pdfFailed: "the system could not make a PDF"
        case .imageFailed: "the system could not draw the sheet as a picture"
        }
    }
}

/// A drawing put on paper: a sheet across (A4, or a larger one for a long list of parts), with a frame and a title block, the views in first-angle projection at one scale
/// and the sizes of the part written beside them. The sheet is a list of lines, circles and texts in millimetres on the paper,
/// x to the right and y up from its lower left corner; the writers turn the list into SVG, DXF or PDF.
public struct CADSheet: Equatable, Sendable {
    /// How a line is drawn: its weight and dashes are the writers' business. `bend` is the line a flat pattern is folded along,
    /// `hatch` the lines that fill the face a section cuts, and `cutting` the marks that show where the section was cut.
    public enum Style: Equatable, Sendable { case frame, title, visible, smooth, hidden, centre, dimension, bend, hatch, cutting }
    public enum Anchor: Equatable, Sendable { case left, centre, right }

    public enum Item: Equatable, Sendable {
        case polyline([SIMD2<Double>], Style)
        case circle(centre: SIMD2<Double>, radius: Double, Style)
        /// Text standing on its baseline with capitals `height` tall; `anchor` says which end of the text is at `at`.
        case text(String, at: SIMD2<Double>, height: Double, anchor: Anchor)
    }

    /// A scale as drawn on paper: `drawing` mm of paper for `part` mm of part, so 2.5:1 enlarges and 1:2.5 reduces.
    public struct Scale: Equatable, Sendable {
        public var drawing: Double
        public var part: Double
        public var factor: Double { drawing / part }
        public var label: String { "\(CADSheet.written(drawing)):\(CADSheet.written(part))" }
    }

    /// Where a view stands on the paper.
    public struct Placement: Equatable, Sendable {
        public var side: CADDrawing.Side
        public var low: SIMD2<Double>
        public var high: SIMD2<Double>
    }

    public var items: [Item]
    /// The paper the sheet is drawn on.
    public let paper: Paper
    /// The scale of the views; the isometric view has the largest scale that fits its corner, at most this one.
    public var scale: Scale
    public var placements: [Placement]
    /// What was written as a size, in the order written: width, height, depth, then each diameter of a round hole.
    public var dimensions: [String]
    /// The lines of the list of parts that no balloon points at, by number: a part every view hides, or one the list has no row for.
    /// Empty for the drawing of one part, which has no list.
    public var unnumbered: [Int] = []

    /// Puts `drawing` on a sheet titled `title`, dated `date`, with the material and the mass of the part in the title block when the
    /// drawing has them. A drawing of an assembly has the list of its parts above the title block and the mass of all of them in it.
    /// The paper is `asked` or, when that is nil, A4, or the smallest larger one that holds the whole list of parts. Throws when the views
    /// do not fit at the smallest scale.
    /// `fits` says, for a diameter in mm, the fit written after it ("H7") wherever the sheet writes that diameter.
    public init(_ drawing: CADDrawing, title: String, date: Date = .now, paper asked: Paper? = nil, fits: [Double: String] = [:]) throws {
        let paper = asked ?? Paper.holding(lines: drawing.bill.count)
        let list = Self.partsList(of: drawing.bill, on: paper)
        let layout = try Layout(drawing.views, keeping: list?.box, on: paper)
        let sizes = Self.dimensions(of: layout.placed.filter { $0.view.side != .iso }, reserved: list.map { [$0.box] } ?? [], on: paper, fits: fits)
        self.paper = paper
        scale = layout.scale
        placements = layout.placed.map { Placement(side: $0.view.side, low: $0.low, high: $0.high) }
        dimensions = sizes.written
        items =
            Self.frame(title: title, scale: layout.scale, date: date, made: Self.made(of: drawing), on: paper) + (list?.items ?? [])
            + layout.placed.flatMap { $0.items() } + sizes.items
        for placed in layout.placed where placed.view.side == .iso {
            items.append(.text("Iso \(placed.scale.label)", at: [(placed.low.x + placed.high.x) / 2, placed.low.y - 4.5], height: 3.5, anchor: .centre))
        }
        if let list {
            var pointed: Set<Int> = []
            for placed in layout.placed where !placed.view.anchors.isEmpty {
                let found = Self.balloons(of: placed, upTo: list.shown, among: Clearance(items, reserved: [list.box], on: paper))
                items += found.items
                pointed.formUnion(found.numbers)
            }
            unnumbered = drawing.bill.indices.map { $0 + 1 }.filter { !pointed.contains($0) }
        }
    }

    /// A length in millimetres as it is written on a drawing: to a hundredth, or to `decimals` places, without trailing zeros.
    /// A number too big for an `Int` (a limit someone typed into a window) is written as Swift writes it, not trapped on.
    public static func written(_ value: Double, decimals: Int = 2) -> String {
        let unit = pow(10.0, Double(decimals))
        let rounded = (value * unit).rounded() / unit
        return rounded == rounded.rounded() && abs(rounded) < 1e15 ? String(Int(rounded)) : String(rounded)
    }
}
