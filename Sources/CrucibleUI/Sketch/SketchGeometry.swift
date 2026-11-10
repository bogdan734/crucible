import CrucibleCAD
import simd

/// Where the parts of a solved sketch are and what a click at a place picks, in millimetres on the sketch plane. A point is
/// named as the sketch's constraints name it: element and point (1 the start of a line, 2 its end, 3 the centre of a circle),
/// and the origin is element -1.
struct SketchGeometry {
    static let origin = CADSketch.Ref(-1, 1)

    let elements: [CADSketch.Element]

    init(_ elements: [CADSketch.Element]) { self.elements = elements }

    func position(of ref: CADSketch.Ref) -> SIMD2<Double>? {
        if ref == Self.origin { return .zero }
        guard elements.indices.contains(ref.element) else { return nil }
        let element = elements[ref.element]
        switch (element.kind, ref.point) {
        case (.line, 1), (.circle, 3): return point(of: element, at: 0)
        case (.line, 2): return point(of: element, at: 1)
        default: return nil
        }
    }

    /// The points an element has that can be picked or joined.
    func points(of element: Int) -> [CADSketch.Ref] {
        guard elements.indices.contains(element) else { return [] }
        return elements[element].kind == .line ? [.init(element, 1), .init(element, 2)] : [.init(element, 3)]
    }

    func length(ofLine element: Int) -> Double? {
        guard let start = position(of: .init(element, 1)), let end = position(of: .init(element, 2)) else { return nil }
        return simd_distance(start, end)
    }

    func radius(ofCircle element: Int) -> Double? {
        guard elements.indices.contains(element), elements[element].kind == .circle else { return nil }
        return elements[element].radius?.plain
    }

    /// The box round every element and the origin.
    var bounds: (low: SIMD2<Double>, high: SIMD2<Double>) {
        var low = SIMD2<Double>.zero, high = SIMD2<Double>.zero
        for index in elements.indices {
            let reach = radius(ofCircle: index) ?? 0
            for ref in points(of: index) {
                guard let at = position(of: ref) else { continue }
                low = simd_min(low, at - reach)
                high = simd_max(high, at + reach)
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

    /// The line or circle whose curve passes nearest to `location`, and within `tolerance` of it.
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
        }
    }
}
