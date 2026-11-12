import Foundation

/// The shape a grain's port is cut to across the grain, centred on its axis. Its exact signed distance, m, negative inside the port, is
/// what the grain burns back by: what is burnt at a web of w is what lies within w of the port.
public enum RocketPort: Hashable, Sendable {
    case circle(radius: Double)
    /// A star of `points` tips `outer` m from the axis, with straight sides to valleys `inner` m from it half way between the tips.
    case star(points: Int, outer: Double, inner: Double)

    func distance(_ point: SIMD2<Double>) -> Double {
        switch self {
        case .circle(let radius):
            return (point * point).sum().squareRoot() - radius
        case .star(let points, let outer, let inner):
            let corners = (0..<2 * points).map { index in
                let (angle, radius) = (Double(index) * .pi / Double(points), index.isMultiple(of: 2) ? outer : inner)
                return SIMD2(radius * cos(angle), radius * sin(angle))
            }
            return Self.polygon(corners, point)
        }
    }

    /// The signed distance from a closed polygon of `corners`, negative inside (Quílez's exact polygon distance).
    private static func polygon(_ corners: [SIMD2<Double>], _ point: SIMD2<Double>) -> Double {
        var nearest = ((point - corners[0]) * (point - corners[0])).sum(), sign = 1.0
        var previous = corners[corners.count - 1]
        for corner in corners {
            let edge = previous - corner, offset = point - corner
            let along = min(max((offset * edge).sum() / (edge * edge).sum(), 0), 1)
            let across = offset - edge * along
            nearest = min(nearest, (across * across).sum())
            let crossings = (point.y >= corner.y, point.y < previous.y, edge.x * offset.y > edge.y * offset.x)
            if (crossings.0 && crossings.1 && crossings.2) || (!crossings.0 && !crossings.1 && !crossings.2) { sign = -sign }
            previous = corner
        }
        return sign * nearest.squareRoot()
    }
}
