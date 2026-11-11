import CrucibleCAD
import Foundation
import simd

extension SketchEditorModel {
    /// A line drawn within this angle of an axis is made to lie on it.
    private static let axisAngle = tan(3 * Double.pi / 180)
    /// Nothing shorter than a micrometre is drawn.
    private static let tiny = 1e-3

    /// A click at `location` (millimetres on the sketch plane), `tolerance` being how far a point reaches: with the select tool
    /// it picks; with a drawing tool it places the next point.
    public func click(at location: SIMD2<Double>, within tolerance: Double, adding: Bool = false) async {
        guard !busy else { return }
        switch tool {
        case .select: pick(at: location, within: tolerance, adding: adding)
        case .line: await drawLine(through: location, within: tolerance)
        case .rectangle: await drawRectangle(through: location, within: tolerance)
        case .circle: await drawCircle(through: location, within: tolerance)
        case .arc: await drawArc(through: location, within: tolerance)
        }
    }

    /// The point of the sketch a click at `location` would join, for the picture to mark; nil where it would be free.
    public func joinTarget(at location: SIMD2<Double>, within tolerance: Double) -> SIMD2<Double>? {
        geometry.nearestPoint(to: location, within: tolerance)?.position
    }

    /// Where a click puts a point: on the nearest point of the sketch within reach, which it is then joined to, else where it was.
    private func place(_ location: SIMD2<Double>, within tolerance: Double) -> Anchor {
        if let near = geometry.nearestPoint(to: location, within: tolerance) { return Anchor(point: near.position, on: near.ref) }
        return Anchor(point: SIMD2(Self.rounded(location.x), Self.rounded(location.y)), on: nil)
    }

    private static func cad(_ point: SIMD2<Double>) -> [CADValue] { [.number(point.x), .number(point.y)] }

    // MARK: Line

    /// Lines go on as a chain: the first click starts one, each later click ends a line and starts the next from there, until a
    /// line ends where the chain began, or the person presses escape or takes another tool.
    private func drawLine(through location: SIMD2<Double>, within tolerance: Double) async {
        var end = place(location, within: tolerance)
        guard let start = anchor else {
            anchor = end
            return
        }
        // A free end that comes near the line of an axis is put on it; an end on a point stays on the point.
        var axis: CADSketch.Constraint.Kind?
        if end.on == nil {
            let way = end.point - start.point
            if abs(way.y) <= abs(way.x) * Self.axisAngle, abs(way.x) > Self.tiny {
                end.point.y = start.point.y
                axis = .horizontal
            } else if abs(way.x) <= abs(way.y) * Self.axisAngle, abs(way.y) > Self.tiny {
                end.point.x = start.point.x
                axis = .vertical
            }
        }
        guard simd_distance(start.point, end.point) > Self.tiny else { return }

        var edited = sketch
        let index = edited.elements.count
        edited.elements.append(.line(Self.cad(start.point), Self.cad(end.point)))
        if let on = start.on { edited.constraints.append(.init(.coincident, .init(index, 1), on)) }
        if let on = end.on { edited.constraints.append(.init(.coincident, .init(index, 2), on)) }
        if let axis { edited.constraints.append(.init(axis, .init(index))) }
        guard await adopt(edited) else { return }
        let closes = start.chainStart.map { simd_distance($0, end.point) < Self.tiny } ?? false
        anchor = closes ? nil : Anchor(point: end.point, on: .init(index, 2), chainStart: start.chainStart ?? start.point)
    }

    // MARK: Rectangle

    /// Two clicks, opposite corners: four lines joined end to start, two horizontal and two vertical, with no size or place given
    /// (they are given by dimensions afterwards, or by joining a corner to a point).
    private func drawRectangle(through location: SIMD2<Double>, within tolerance: Double) async {
        let second = place(location, within: tolerance)
        guard let first = anchor else {
            anchor = second
            return
        }
        let (low, high) = (first.point, second.point)
        guard abs(high.x - low.x) > Self.tiny, abs(high.y - low.y) > Self.tiny else { return }

        var edited = sketch
        let at = edited.elements.count
        let corners = [low, SIMD2(high.x, low.y), high, SIMD2(low.x, high.y)]
        for side in 0..<4 { edited.elements.append(.line(Self.cad(corners[side]), Self.cad(corners[(side + 1) % 4]))) }
        for side in 0..<4 { edited.constraints.append(.init(.coincident, .init(at + side, 2), .init(at + (side + 1) % 4, 1))) }
        for side in [0, 2] { edited.constraints.append(.init(.horizontal, .init(at + side))) }
        for side in [1, 3] { edited.constraints.append(.init(.vertical, .init(at + side))) }
        if let on = first.on { edited.constraints.append(.init(.coincident, .init(at, 1), on)) }
        if let on = second.on { edited.constraints.append(.init(.coincident, .init(at + 2, 1), on)) }
        if await adopt(edited) { anchor = nil }
    }

    // MARK: Circle

    /// Two clicks: the centre, then a point on the circle.
    private func drawCircle(through location: SIMD2<Double>, within tolerance: Double) async {
        guard let centre = anchor else {
            anchor = place(location, within: tolerance)
            return
        }
        let radius = Self.rounded(simd_distance(centre.point, location))
        guard radius > Self.tiny else { return }
        var edited = sketch
        let index = edited.elements.count
        edited.elements.append(.circle(center: Self.cad(centre.point), radius: .number(radius)))
        if let on = centre.on { edited.constraints.append(.init(.coincident, .init(index, 3), on)) }
        if await adopt(edited) { anchor = nil }
    }

    // MARK: Arc

    /// Three clicks: the centre, the start and the end. The radius is the distance from the centre to the start; the end only
    /// gives the direction in which the arc stops, and the arc runs counter-clockwise from the start to there. The centre and
    /// the start are joined to the points they are put on, the end to the one it is put on if that lies on the circle already.
    private func drawArc(through location: SIMD2<Double>, within tolerance: Double) async {
        guard let begun = anchor else {
            anchor = place(location, within: tolerance)
            return
        }
        let click = place(location, within: tolerance)
        guard let start = begun.start else {
            guard simd_distance(begun.point, click.point) > Self.tiny else { return }
            anchor?.start = click.point
            anchor?.startOn = click.on
            return
        }
        let radius = simd_distance(begun.point, start)
        let way = click.point - begun.point
        let reach = simd_length(way)
        guard reach > Self.tiny else { return }
        let stop = begun.point + way / reach * radius

        var edited = sketch
        let index = edited.elements.count
        edited.elements.append(
            .arc(center: Self.cad(begun.point), start: Self.cad(start), end: Self.cad(SIMD2(Self.rounded(stop.x), Self.rounded(stop.y)))))
        if let on = begun.on { edited.constraints.append(.init(.coincident, .init(index, 3), on)) }
        if let on = begun.startOn { edited.constraints.append(.init(.coincident, .init(index, 1), on)) }
        if let on = click.on, abs(reach - radius) <= Self.tiny { edited.constraints.append(.init(.coincident, .init(index, 2), on)) }
        if await adopt(edited) { anchor = nil }
    }
}
