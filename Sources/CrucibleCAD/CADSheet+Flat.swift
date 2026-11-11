import Foundation
import simd

extension CADSheet {
    /// The room for a blank: the area less the room left of it for the number of a vertical size, under it for the width written
    /// below it, and a margin at the right.
    private static let blankMargin = 8.0
    private static let blankRoom = (
        low: SIMD2<Double>(Paper.a4.area.low.x + 30, Paper.a4.area.low.y + bottomRoom),
        high: SIMD2<Double>(Paper.a4.area.high.x - blankMargin, Paper.a4.area.high.y)
    )
    private static let bendLabelHeight = 2.5

    /// Puts the flat pattern `pattern` on a sheet titled `title`, dated `date`: the blank at the largest scale of the series that
    /// stands in its room, its holes (each round one with centre lines) and each bend line with its direction, angle and radius,
    /// the width and height of the blank and the diameter of each round hole, and, in the corner left of the title block, the
    /// thickness of the sheet and the k its bends were laid out with. Throws when the blank does not fit at the smallest scale.
    public init(_ pattern: CADFlatPattern, title: String, date: Date = .now) throws {
        let bounds = pattern.bounds
        let rounds = pattern.holes.compactMap { hole -> Round? in
            if case .circle(let centre, let radius) = hole { (centre, radius) } else { nil }
        }
        let spots = Self.spots(of: rounds, threads: [])
        // The heights of the holes are written right of the blank, which takes more room than the margin there.
        var room = Self.blankRoom.high - Self.blankRoom.low
        if Self.writesHeights(spots, in: bounds) { room.x -= Self.ordinateRoom - Self.blankMargin }
        guard let scale = Self.scales.first(where: { bounds.size.x * $0.factor <= room.x && bounds.size.y * $0.factor <= room.y }) else {
            throw CADSheetError.blankDoesNotFit
        }
        let size = bounds.size * scale.factor
        let origin = Self.blankRoom.low + (room - size) / 2
        func place(_ point: SIMD2<Double>) -> SIMD2<Double> { origin + (point - bounds.low) * scale.factor }

        let blank = Placed(view: .init(side: .top, visible: [], smooth: [], hidden: []), bounds: bounds, scale: scale, origin: origin)
        var items = Self.frame(title: title, scale: scale, date: date, on: .a4)
        for bend in pattern.bends {
            let line = [place(bend.from), place(bend.to)]
            let angle = Self.written(bend.angle, decimals: 1), radius = Self.written(bend.radius)
            items.append(.polyline(line, .bend))
            items.append(Self.label("\(bend.raised ? "UP" : "DOWN") \(angle)° R\(radius)", on: line))
        }
        items.append(.polyline(pattern.outline.map(place), .visible))
        for hole in pattern.holes {
            switch hole {
            case .line(let points): items.append(.polyline(points.map(place), .visible))
            case .circle(let centre, let radius): items.append(.circle(centre: place(centre), radius: radius * scale.factor, .visible))
            }
        }
        let width = Self.written(bounds.size.x), height = Self.written(bounds.size.y)
        let places = Self.ordinates(of: spots, in: blank)
        let sizes = Self.horizontal(origin, origin + size, text: width) + Self.vertical(origin, origin + size, text: height)
        let holes = Self.holeSizes(rounds, threads: [], at: place, factor: scale.factor, among: Clearance(items + sizes + places.items))
        items += sizes + holes.items + places.items
        items += Self.notes(thickness: pattern.thickness, k: pattern.k, bends: !pattern.bends.isEmpty)

        self.items = items
        paper = .a4
        self.scale = scale
        placements = []
        dimensions = [width, height] + holes.written + places.written
    }

    /// The label of a bend line: over a line across the sheet, right of one that goes up and down.
    private static func label(_ text: String, on line: [SIMD2<Double>]) -> Item {
        let middle = (line[0] + line[1]) / 2, along = line[1] - line[0]
        if abs(along.x) >= abs(along.y) {
            return .text(text, at: [middle.x, middle.y + 1.2], height: bendLabelHeight, anchor: .centre)
        }
        return .text(text, at: [middle.x + 1.5, middle.y - bendLabelHeight / 2], height: bendLabelHeight, anchor: .left)
    }

    /// What the paper says besides the picture, in the corner left of the title block.
    private static func notes(thickness: Double, k: Double, bends: Bool) -> [Item] {
        let left = Paper.a4.frameBox.low.x + 3, bottom = Paper.a4.frameBox.low.y
        var notes: [Item] = [
            .text("Sheet \(written(thickness)) mm thick, bend allowance k = \(written(k))", at: [left, bottom + 15], height: textHeight, anchor: .left)
        ]
        if bends {
            notes.append(.text("Bends UP rise toward the viewer, DOWN away from it", at: [left, bottom + 9], height: bendLabelHeight, anchor: .left))
        }
        return notes
    }
}
