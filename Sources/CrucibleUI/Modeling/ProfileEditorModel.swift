import CrucibleCore
import CrucibleGeometry
import simd

/// The outline being edited in the sketch editor. With `symmetric` only the half at x ≥ 0 is edited and the other
/// half mirrors it; the result goes back to the model as one command.
struct ProfileEditorModel: Equatable {
    /// Edited points: the whole outline, or its half at x ≥ 0 from the bottom of the axis round to the top.
    private(set) var points: [SIMD2<Double>]
    private(set) var symmetric = false
    var smooth: Bool
    var selected: Int?

    init(outline: [SIMD2<Double>], smooth: Bool) {
        points = outline
        self.smooth = smooth
    }

    /// The closed outline the shape gets.
    var outline: [SIMD2<Double>] {
        guard symmetric else { return points }
        return points + points.reversed().filter { $0.x > 1e-9 }.map { SIMD2(-$0.x, $0.y) }
    }

    mutating func move(_ index: Int, to point: SIMD2<Double>) {
        guard points.indices.contains(index) else { return }
        // On the axis a mirrored point stays on the axis.
        let onAxis = symmetric && (index == 0 || index == points.count - 1)
        points[index] = onAxis ? SIMD2(0, point.y) : SIMD2(symmetric ? Swift.max(point.x, 0) : point.x, point.y)
    }

    /// Adds a point on the edge that starts at `edge`; returns its index.
    @discardableResult
    mutating func insert(after edge: Int, at point: SIMD2<Double>) -> Int {
        let index = Swift.min(edge + 1, points.count)
        points.insert(point, at: index)
        selected = index
        return index
    }

    /// Removes a point, keeping at least three in the outline.
    mutating func delete(_ index: Int) {
        guard points.indices.contains(index), outline.count > 3 else { return }
        points.remove(at: index)
        selected = nil
    }

    /// Mirror about x = 0: keeps the half at x ≥ 0, from the lowest point on the axis round to the highest.
    mutating func setSymmetric(_ on: Bool) {
        guard on != symmetric else { return }
        if on {
            let right = points.filter { $0.x >= 0 }
            guard right.count >= 2 else { return }
            let low = right.min { $0.y < $1.y }!
            let high = right.max { $0.y < $1.y }!
            points = [SIMD2(0, low.y)] + right.filter { $0.x > 1e-9 }.sorted { $0.y < $1.y } + [SIMD2(0, high.y)]
        } else {
            points = outline
        }
        symmetric = on
        selected = nil
    }

    /// The edge nearest to a point and its distance.
    func nearestEdge(to point: SIMD2<Double>) -> (index: Int, distance: Double)? {
        let shape = points
        guard shape.count >= 2 else { return nil }
        let edges = symmetric ? shape.count - 1 : shape.count
        return (0..<edges).map { i -> (Int, Double) in
            let a = shape[i]
            let b = shape[(i + 1) % shape.count]
            let along = b - a
            let t = simd_clamp(simd_dot(point - a, along) / Swift.max(simd_length_squared(along), 1e-12), 0, 1)
            return (i, simd_distance(point, a + t * along))
        }.min { $0.1 < $1.1 }
    }

    /// One command: the outline and the smoothing.
    func command(for id: ComponentID, key: ParamKey) -> Command {
        .batch([.set(id, key, .points(outline)), .set(id, "smooth", .flag(smooth))])
    }

    /// The curve the shape will really have, for drawing.
    var preview: [SIMD2<Double>] { Profile.prepared(outline, smooth: smooth) }
}
