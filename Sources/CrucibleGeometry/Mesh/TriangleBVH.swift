import simd

/// Triangles in a tree of boxes, so that a ray has to look at few of them.
struct TriangleBVH {
    typealias Corners = (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)

    private struct Node {
        var low: SIMD3<Double>
        var high: SIMD3<Double>
        /// A leaf: the first of its triangles in `order`. An inner node: the index of its second child; the first follows it.
        var start: Int
        /// Triangles in a leaf; 0 for an inner node.
        var count: Int
    }

    private static let leafSize = 4
    private let triangles: [Corners]
    private let order: [Int]
    private let nodes: [Node]

    init(_ triangles: [Corners]) {
        self.triangles = triangles
        var order = Array(triangles.indices)
        var nodes: [Node] = []
        if !triangles.isEmpty {
            let centres = triangles.map { ($0.0 + $0.1 + $0.2) / 3 }
            Self.build(0, triangles.count, &order, triangles, centres, &nodes)
        }
        self.order = order
        self.nodes = nodes
    }

    private static func build(
        _ first: Int, _ end: Int, _ order: inout [Int], _ triangles: [Corners], _ centres: [SIMD3<Double>], _ nodes: inout [Node]
    ) {
        var low = SIMD3<Double>(repeating: .infinity)
        var high = -low
        var centreLow = low
        var centreHigh = high
        for i in first..<end {
            let t = triangles[order[i]]
            low = simd_min(low, simd_min(t.0, simd_min(t.1, t.2)))
            high = simd_max(high, simd_max(t.0, simd_max(t.1, t.2)))
            centreLow = simd_min(centreLow, centres[order[i]])
            centreHigh = simd_max(centreHigh, centres[order[i]])
        }
        // A box a hair too big: a flat triangle gives a box of no thickness, and a ray that starts in its plane would divide 0 by 0.
        let pad = 1e-9 * Swift.max(simd_length(high - low), 1e-12)
        let index = nodes.count
        nodes.append(Node(low: low - pad, high: high + pad, start: first, count: end - first))
        guard end - first > leafSize else { return }
        let spread = centreHigh - centreLow
        let axis = spread.x >= spread.y && spread.x >= spread.z ? 0 : (spread.y >= spread.z ? 1 : 2)
        guard spread[axis] > 0 else { return }
        order[first..<end].sort { centres[$0][axis] < centres[$1][axis] }
        let middle = (first + end) / 2
        build(first, middle, &order, triangles, centres, &nodes)
        nodes[index].start = nodes.count
        nodes[index].count = 0
        build(middle, end, &order, triangles, centres, &nodes)
    }

    /// How far along `direction` (a unit vector) from `origin` the ray meets `triangle`; nil when it does not, or meets it behind it.
    /// An edge belongs to both triangles that share it, so that a ray through an edge is not lost between them.
    static func distance(from origin: SIMD3<Double>, along direction: SIMD3<Double>, to triangle: Corners) -> Double? {
        let edge1 = triangle.1 - triangle.0
        let edge2 = triangle.2 - triangle.0
        let pivot = simd_cross(direction, edge2)
        let determinant = simd_dot(edge1, pivot)
        guard abs(determinant) > 1e-30 else { return nil }
        let toOrigin = origin - triangle.0
        let u = simd_dot(toOrigin, pivot) / determinant
        guard u >= -1e-9, u <= 1 + 1e-9 else { return nil }
        let across = simd_cross(toOrigin, edge1)
        let v = simd_dot(direction, across) / determinant
        guard v >= -1e-9, u + v <= 1 + 1e-9 else { return nil }
        let t = simd_dot(edge2, across) / determinant
        return t > 0 ? t : nil
    }

    /// The distance to the nearest triangle the ray meets farther than `minimum`, leaving out the triangle `skipping`.
    func firstHit(from origin: SIMD3<Double>, along direction: SIMD3<Double>, skipping skipped: Int, farther minimum: Double) -> Double? {
        guard !nodes.isEmpty else { return nil }
        let inverse = 1 / direction
        var best = Double.infinity
        withUnsafeTemporaryAllocation(of: Int.self, capacity: 64) { stack in
            stack[0] = 0
            var depth = 1
            while depth > 0 {
                depth -= 1
                let at = stack[depth]
                let node = nodes[at]
                let toLow = (node.low - origin) * inverse
                let toHigh = (node.high - origin) * inverse
                let enter = simd_reduce_max(simd_min(toLow, toHigh))
                let leave = simd_reduce_min(simd_max(toLow, toHigh))
                guard enter <= leave, leave > minimum, enter < best else { continue }
                if node.count > 0 {
                    for slot in node.start..<(node.start + node.count) {
                        let index = order[slot]
                        guard index != skipped, let t = Self.distance(from: origin, along: direction, to: triangles[index]),
                            t > minimum, t < best
                        else { continue }
                        best = t
                    }
                } else {
                    stack[depth] = at + 1
                    stack[depth + 1] = node.start
                    depth += 2
                }
            }
        }
        return best.isFinite ? best : nil
    }
}
