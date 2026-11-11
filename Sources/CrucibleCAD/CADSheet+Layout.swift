import Foundation
import simd

extension CADSheet {
    /// Room between views for a size and its number.
    static let gap = 24.0
    /// Room left of the first view for a vertical size and its number of `figures` characters, 2 mm clear of the frame: 22 mm for the
    /// three of a size like 120, more for one like 19.54.
    static func edge(figures: Int) -> Double { max(22, verticalReach(figures: figures) + 2) }
    /// Room under the last row for the width written below it.
    static let bottomRoom = 12.0
    /// The smallest corner the isometric view may be put in, and the margin and caption inside it.
    static let isoRoom = SIMD2<Double>(45, 40)
    static let isoMargin = 4.0
    static let isoCaption = 6.0
    /// The margin of a view that has balloons: room for a circle of 7 mm and a leader of 2 to 3 mm to it. A balloon can also stand in a
    /// clear place of the view itself.
    static let balloonMargin = 10.0

    /// The scales of GOST 2.302, largest first: from memory, not checked against the standard.
    static let scales: [Scale] = [
        (100, 1), (50, 1), (40, 1), (20, 1), (10, 1), (5, 1), (4, 1), (2.5, 1), (2, 1), (1, 1), (1, 2), (1, 2.5), (1, 4), (1, 5), (1, 10),
        (1, 15), (1, 20), (1, 25), (1, 40), (1, 50), (1, 75), (1, 100), (1, 200), (1, 400), (1, 500), (1, 800), (1, 1000),
    ].map { Scale(drawing: $0.0, part: $0.1) }

    /// First-angle projection: across, the right view, the front, the left view and the back; the bottom view above the front, the
    /// top view below it. The isometric view is put in the corner that is left, below the left view, at a scale of its own, so
    /// the grid does not take it.
    private static func cell(of side: CADDrawing.Side) -> (column: Int, row: Int) {
        switch side {
        case .bottom: (1, 0)
        case .right: (0, 1)
        case .front: (1, 1)
        case .left: (2, 1)
        case .back: (3, 1)
        case .top: (1, 2)
        case .iso: (2, 2)
        }
    }

    /// A view on the paper: `origin` is where the lower left corner of its box stands.
    struct Placed {
        var view: CADDrawing.View
        var bounds: CADDrawing.Bounds
        var scale: Scale
        var origin: SIMD2<Double>
        /// The room kept round the isometric view inside its corner, which its balloons stand in; nothing for the views of the grid.
        var margin = 0.0
        /// The paper it stands on.
        var paper = Paper.a4

        var low: SIMD2<Double> { origin }
        var high: SIMD2<Double> { origin + bounds.size * scale.factor }
        /// What the view needs of the paper: its box, the width written under it, and right of it the heights of its holes.
        var claim: Box {
            Box(low: low - SIMD2(0, CADSheet.bottomRoom), high: high + SIMD2(CADSheet.writesHeights(view) ? CADSheet.ordinateRoom : 0, 0))
        }

        func point(_ point: SIMD2<Double>) -> SIMD2<Double> { origin + (point - bounds.low) * scale.factor }

        func items() -> [Item] {
            // What is behind comes first, so that what is seen is drawn over it. The isometric view shows what is seen.
            var sets: [(strokes: [CADDrawing.Stroke], style: Style)] = [(view.smooth, .smooth), (view.visible, .visible)]
            if view.side != .iso { sets.insert((view.hidden, .hidden), at: 0) }
            let strokes = sets.flatMap { set in
                set.strokes.map { stroke -> Item in
                    switch stroke {
                    case .line(let points): .polyline(points.map(point), set.style)
                    case .circle(let centre, let radius): .circle(centre: point(centre), radius: radius * scale.factor, set.style)
                    }
                }
            }
            let trails = view.trails.map { Item.polyline($0.map(point), .centre) }
            let axes = view.axes.map { Item.polyline($0.map(point), .centre) }
            return strokes + axes + trails + sectionItems() + cutMarks()
        }
    }

    struct Layout {
        var scale: Scale
        var placed: [Placed]

        /// The largest scale of the series at which the views stand in their places, with their sizes beside them, and the
        /// isometric view, if there is one, has a room. Nothing stands in `clear`, the room of the list of parts.
        init(_ views: [CADDrawing.View], keeping clear: Box? = nil, on paper: Paper) throws {
            let orthographic = views.filter { $0.side != .iso }
            let iso = views.first { $0.side == .iso }
            // A view with balloons is given room for them. (The corner of the largest table, 13 rows, is still 54 mm high at the
            // smallest scale, and that is room enough.)
            let margin = (iso?.anchors.isEmpty ?? true) ? CADSheet.isoMargin : CADSheet.balloonMargin
            for scale in CADSheet.scales {
                guard let grid = Self.arrange(orthographic, at: scale, corner: iso != nil, margin: margin, keeping: clear, on: paper) else { continue }
                var placed = grid.placed
                if let iso {
                    // The room that gives it the largest scale; of equal ones the first, the corner under the left view.
                    // An exploded view, pulled apart to show how the parts go together, is what the sheet is for: it takes the largest scale its
                    // room allows, not only the scale of the grid.
                    let limit = iso.trails.isEmpty ? scale : CADSheet.scales[0]
                    let fitted = grid.rooms.compactMap { Self.fit(iso, in: $0, atMost: limit, margin: margin, on: paper) }
                    guard let best = fitted.max(by: { $0.scale.factor < $1.scale.factor }) else { throw CADSheetError.doesNotFit(paper) }
                    placed.append(best)
                }
                self.scale = scale
                self.placed = placed
                return
            }
            throw CADSheetError.doesNotFit(paper)
        }

        /// The views of the grid at `scale`, and, when `wanted`, the rooms the isometric view may stand in, in the order they are tried:
        /// the corner under the left view, and the strip right of all the views, as high as the sheet allows. The strip is the roomier
        /// when a long list of parts takes the bottom of the corner; each room is at least as large as the least the view needs.
        private static func arrange(
            _ views: [CADDrawing.View], at scale: Scale, corner wanted: Bool, margin: Double, keeping clear: Box?, on paper: Paper
        ) -> (placed: [Placed], rooms: [(low: SIMD2<Double>, high: SIMD2<Double>)])? {
            let area = paper.area, gap = CADSheet.gap
            let cells = views.map { (view: $0, bounds: $0.bounds, at: CADSheet.cell(of: $0.side)) }
            let columns = Set(cells.map(\.at.column)).sorted(), rows = Set(cells.map(\.at.row)).sorted()
            func width(of column: Int) -> Double { (cells.filter { $0.at.column == column }.map { $0.bounds.size.x }.max() ?? 0) * scale.factor }
            func height(of row: Int) -> Double { (cells.filter { $0.at.row == row }.map { $0.bounds.size.y }.max() ?? 0) * scale.factor }

            var left: [Int: Double] = [:], top: [Int: Double] = [:]
            let figures = cells.filter { $0.at.column == columns.first }.map { written($0.bounds.size.y).count }.max() ?? 0
            var x = area.low.x + CADSheet.edge(figures: figures), y = area.high.y
            for column in columns {
                left[column] = x
                x += width(of: column) + gap
            }
            for row in rows {
                top[row] = y
                y -= height(of: row) + gap
            }
            // x and y are one gap past the last column and row. Right of the last column stand the heights of its holes.
            let heights = cells.contains { $0.at.column == columns.last && CADSheet.writesHeights($0.view) } ? CADSheet.ordinateRoom : 0
            guard x - gap + heights <= area.high.x, y + gap - CADSheet.bottomRoom >= area.low.y else { return nil }

            let placed = cells.map { cell in
                let column = cell.at.column, row = cell.at.row
                let room = SIMD2(width(of: column), height(of: row)), size = cell.bounds.size * scale.factor
                let origin = SIMD2(left[column, default: 0], top[row, default: 0] - room.y) + (room - size) / 2
                return Placed(view: cell.view, bounds: cell.bounds, scale: scale, origin: origin, paper: paper)
            }
            if let clear, placed.contains(where: { $0.claim.overlaps(clear) }) { return nil }
            guard wanted else { return (placed, []) }
            // The corner of the isometric view: right of the front's column and the top view, below the front's row.
            let beside = columns.filter { $0 <= 1 }.map { left[$0, default: 0] + width(of: $0) + gap }.max() ?? area.low.x
            let under = rows.filter { $0 <= 1 }.map { top[$0, default: 0] - height(of: $0) - gap }.min() ?? area.high.y
            let floor = max(area.low.y, clear?.high.y ?? area.low.y)
            let corner = (low: SIMD2(beside, floor), high: SIMD2(area.high.x, under))
            // The strip: right of every view and what is written beside it, half a gap from them (the margin of the isometric view is the rest).
            let strip = (low: SIMD2((placed.map(\.claim.high.x).max() ?? area.low.x) + gap / 2, floor), high: area.high)
            let extra = 2 * (margin - CADSheet.isoMargin)
            let rooms = [corner, strip].filter {
                $0.high.x - $0.low.x >= CADSheet.isoRoom.x + extra && $0.high.y - $0.low.y >= CADSheet.isoRoom.y + extra
            }
            return rooms.isEmpty ? nil : (placed, rooms)
        }

        /// The isometric view at the largest scale that is no larger than `limit` and lets it stand in `room`, with its caption; nil when
        /// it fits at none.
        private static func fit(
            _ view: CADDrawing.View, in room: (low: SIMD2<Double>, high: SIMD2<Double>), atMost limit: Scale, margin: Double, on paper: Paper
        ) -> Placed? {
            let bounds = view.bounds
            let inside = SIMD2(room.high.x - room.low.x - 2 * margin, room.high.y - room.low.y - 2 * margin - CADSheet.isoCaption)
            guard
                let scale = CADSheet.scales.first(where: {
                    $0.factor <= limit.factor && bounds.size.x * $0.factor <= inside.x && bounds.size.y * $0.factor <= inside.y
                })
            else { return nil }
            let size = bounds.size * scale.factor
            let origin = SIMD2(room.low.x + margin, room.low.y + margin + CADSheet.isoCaption) + (inside - size) / 2
            return Placed(view: view, bounds: bounds, scale: scale, origin: origin, margin: margin, paper: paper)
        }
    }
}
