import CrucibleCAD
import Foundation
import simd

/// Where the parts of a solved sketch are and what a click at a place picks, in millimetres on the sketch plane. A point is
/// named as the sketch's constraints name it: element and point (1 the start of a line or an arc, 2 its end, 3 the centre of a
/// circle or an arc), and the origin is element -1.
struct SketchGeometry {
    static let origin = CADSketch.Ref(-1, 1)

    /// An arc: the circle it lies on, the angle of its start and how far it runs counter-clockwise from there, in radians.
    struct Arc {
        let centre: SIMD2<Double>
        let radius: Double
        let start: Double
        let sweep: Double

        /// An arc whose end is its start is the whole circle, as the solver has it.
        init(centre: SIMD2<Double>, from start: SIMD2<Double>, to end: SIMD2<Double>) {
            self.centre = centre
            radius = simd_distance(centre, start)
            self.start = Self.angle(of: start - centre)
            let sweep = Self.turn(from: self.start, to: Self.angle(of: end - centre))
            self.sweep = sweep > 1e-9 ? sweep : 2 * .pi
        }

        func point(at angle: Double) -> SIMD2<Double> { centre + radius * SIMD2(cos(angle), sin(angle)) }

        /// Points along it from its start to its end, close enough together to draw as a curve.
        func outline() -> [SIMD2<Double>] {
            let steps = Swift.max(8, Int((sweep / (.pi / 32)).rounded(.up)))
            return (0...steps).map { point(at: start + sweep * Double($0) / Double(steps)) }
        }

        /// How far counter-clockwise from the start `angle` lies, from 0 up to a full turn.
        func distance(to angle: Double) -> Double { Self.turn(from: start, to: angle) }

        static func angle(of offset: SIMD2<Double>) -> Double { atan2(offset.y, offset.x) }

        private static func turn(from start: Double, to angle: Double) -> Double {
            let turn = (angle - start).truncatingRemainder(dividingBy: 2 * .pi)
            return turn < 0 ? turn + 2 * .pi : turn
        }
    }

    let elements: [CADSketch.Element]

    init(_ elements: [CADSketch.Element]) { self.elements = elements }

    func position(of ref: CADSketch.Ref) -> SIMD2<Double>? {
        if ref == Self.origin { return .zero }
        guard elements.indices.contains(ref.element) else { return nil }
        let element = elements[ref.element]
        // A line is its start and end, a circle its centre, an arc its centre, start and end.
        switch (element.kind, ref.point) {
        case (.line, 1), (.circle, 3), (.arc, 3): return point(of: element, at: 0)
        case (.line, 2), (.arc, 1): return point(of: element, at: 1)
        case (.arc, 2): return point(of: element, at: 2)
        default: return nil
        }
    }

    /// The points an element has that can be picked or joined.
    func points(of element: Int) -> [CADSketch.Ref] {
        guard elements.indices.contains(element) else { return [] }
        switch elements[element].kind {
        case .line: return [.init(element, 1), .init(element, 2)]
        case .circle: return [.init(element, 3)]
        case .arc: return [.init(element, 1), .init(element, 2), .init(element, 3)]
        }
    }

    /// The arc that element `index` is; nil for anything else.
    func arc(_ index: Int) -> Arc? {
        guard elements.indices.contains(index), elements[index].kind == .arc,
            let centre = position(of: .init(index, 3)), let start = position(of: .init(index, 1)), let end = position(of: .init(index, 2))
        else { return nil }
        return Arc(centre: centre, from: start, to: end)
    }

    func outline(ofArc index: Int) -> [SIMD2<Double>] { arc(index)?.outline() ?? [] }

    func length(ofLine element: Int) -> Double? {
        guard let start = position(of: .init(element, 1)), let end = position(of: .init(element, 2)) else { return nil }
        return simd_distance(start, end)
    }

    /// The radius of a circle, or of the circle an arc lies on; nil for a line.
    func radius(of element: Int) -> Double? {
        guard elements.indices.contains(element) else { return nil }
        return elements[element].kind == .circle ? elements[element].radius?.plain : arc(element)?.radius
    }

    /// The box round every element and the origin.
    var bounds: (low: SIMD2<Double>, high: SIMD2<Double>) {
        var low = SIMD2<Double>.zero, high = SIMD2<Double>.zero
        func include(_ at: SIMD2<Double>, reach: Double = 0) {
            low = simd_min(low, at - reach)
            high = simd_max(high, at + reach)
        }
        for index in elements.indices {
            for ref in points(of: index) {
                guard let at = position(of: ref) else { continue }
                include(at, reach: elements[index].kind == .circle ? radius(of: index) ?? 0 : 0)
            }
            // An arc reaches past its ends where it crosses an axis.
            guard let arc = arc(index) else { continue }
            for quarter in 0..<4 {
                let angle = Double(quarter) * .pi / 2
                if arc.distance(to: angle) <= arc.sweep { include(arc.point(at: angle)) }
            }
        }
        return (low, high)
    }

    /// The point (the origin counted) nearest to `location` and within `tolerance` of it.
    func nearestPoint(to location: SIMD2<Double>, within tolerance: Double) -> (ref: CADSketch.Ref, position: SIMD2<Double>)? {
        let candidates = [Self.origin] + elements.indices.flatMap(points(of:))
        return candidates.compactMap { ref in position(of: ref).map { (ref, $0) } }
            .filter { simd_distance($0.1, location) <= tolerance }
            .min { simd_distance($0.1, location) < simd_distance($1.1, location) }
    }

    /// The line, circle or arc whose curve passes nearest to `location`, and within `tolerance` of it.
    func nearestElement(to location: SIMD2<Double>, within tolerance: Double) -> Int? {
        elements.indices.compactMap { index in distance(from: location, toElement: index).map { (index, $0) } }
            .filter { $0.1 <= tolerance }
            .min { $0.1 < $1.1 }?.0
    }

    /// What a click picks: a point before an element, and nothing where there is neither.
    func pick(at location: SIMD2<Double>, within tolerance: Double) -> CADSketch.Ref? {
        if let point = nearestPoint(to: location, within: tolerance) { return point.ref }
        return nearestElement(to: location, within: tolerance).map { CADSketch.Ref($0, 0) }
    }

    private func point(of element: CADSketch.Element, at index: Int) -> SIMD2<Double>? {
        guard element.points.indices.contains(index), element.points[index].count == 2 else { return nil }
        return SIMD2(element.points[index][0].plain ?? 0, element.points[index][1].plain ?? 0)
    }

    private func distance(from location: SIMD2<Double>, toElement index: Int) -> Double? {
        let element = elements[index]
        switch element.kind {
        case .line:
            guard let start = position(of: .init(index, 1)), let end = position(of: .init(index, 2)) else { return nil }
            let along = end - start
            let t = simd_clamp(simd_dot(location - start, along) / Swift.max(simd_length_squared(along), 1e-12), 0, 1)
            return simd_distance(location, start + t * along)
        case .circle:
            guard let centre = position(of: .init(index, 3)), let radius = element.radius?.plain else { return nil }
            return abs(simd_distance(location, centre) - radius)
        case .arc:
            guard let arc = arc(index), let start = position(of: .init(index, 1)), let end = position(of: .init(index, 2)) else { return nil }
            let offset = location - arc.centre
            // Off the span of the arc, the nearest of it is an end.
            if arc.distance(to: Arc.angle(of: offset)) <= arc.sweep { return abs(simd_length(offset) - arc.radius) }
            return Swift.min(simd_distance(location, start), simd_distance(location, end))
        }
    }
}
