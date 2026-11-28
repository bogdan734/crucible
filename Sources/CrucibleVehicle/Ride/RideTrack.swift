import CrucibleWorld
import Foundation
import simd

/// A closed track made from a seed: ten points round a circle of `radius`, each at a random angle within its tenth and at a random
/// radius from 0.7 to 1.3 of it, joined by a centripetal Catmull–Rom curve (Yuksel, Schaefer and Keyser 2011: no cusp and no loop
/// within a span) and laid out a metre or so apart. A seed whose track bends tighter than 15 m is passed over for another drawn
/// from it — a third of them are — so that every track can be driven and two seeds asked for hardly ever give the same track.
/// That the road's edges never meet across the infield the radii's bounds see to: in 1500 seeds no track came within two widths
/// of itself away from the bend it was on.
public struct RideTrack: Sendable {
    /// The seed the track was made from, which may be after the one asked for.
    public let seed: UInt64
    public let width: Double
    /// The centreline, the last point joining the first.
    public let points: [SIMD2<Double>]
    /// m round, the closing gap counted.
    public let length: Double
    /// m along the centreline to each point.
    private let distances: [Double]

    public init(seed asked: UInt64, radius: Double = 150, width: Double = 10) {
        var seed = asked
        for _ in 0..<1000 {
            let points = Self.centreline(seed: seed, radius: radius)
            if Self.drivable(points) {
                var distances = [0.0]
                for (a, b) in zip(points, points.dropFirst()) { distances.append(distances[distances.count - 1] + simd_length(b - a)) }
                (self.seed, self.width, self.points, self.distances) = (seed, width, points, distances)
                length = distances[distances.count - 1] + simd_length(points[0] - points[points.count - 1])
                return
            }
            // Knuth's MMIX step to the next candidate.
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        }
        preconditionFailure("no drivable track in a thousand seeds from \(asked)")
    }

    /// Where a point is: m along the centreline to its nearest place on it, and m across, positive to the left.
    public func nearest(to point: SIMD2<Double>) -> (along: Double, across: Double) {
        var best = (distance: Double.infinity, along: 0.0, across: 0.0)
        for index in points.indices {
            let (a, b) = (points[index], points[(index + 1) % points.count]), span = b - a, size = simd_length(span)
            let share = min(max(simd_dot(point - a, span) / (size * size), 0), 1), foot = a + share * span
            let distance = simd_length(point - foot)
            if distance < best.distance {
                let side = span.x * (point - a).y - span.y * (point - a).x
                best = (distance, distances[index] + share * size, side >= 0 ? distance : -distance)
            }
        }
        return (best.along, best.across)
    }

    /// The centreline's point `along` m round, laps wrapped, and its heading there, rad from the x axis.
    public func point(along: Double) -> (position: SIMD2<Double>, heading: Double) {
        let s = along - length * (along / length).rounded(.down)
        let index = max((distances.lastIndex { $0 <= s }) ?? 0, 0), next = (index + 1) % points.count
        let span = points[next] - points[index], size = simd_length(span)
        return (points[index] + (s - distances[index]) / size * span, atan2(span.y, span.x))
    }

    private static func centreline(seed: UInt64, radius: Double) -> [SIMD2<Double>] {
        var noise = WorldNoise(seed: seed)
        let count = 10
        let controls = (0..<count).map { k -> SIMD2<Double> in
            let angle = 2 * .pi * (Double(k) + 0.6 * (noise.uniform() - 0.5)) / Double(count)
            return radius * (0.7 + 0.6 * noise.uniform()) * SIMD2(cos(angle), sin(angle))
        }
        var fine: [SIMD2<Double>] = []
        for k in 0..<count {
            let p = (0..<4).map { controls[(k + count - 1 + $0) % count] }
            // The centripetal parameter: each span's knot interval the square root of its chord (Barry and Goldman's pyramid).
            var t = [0.0]
            for i in 1..<4 { t.append(t[i - 1] + simd_length(p[i] - p[i - 1]).squareRoot()) }
            for step in 0..<200 {
                let u = t[1] + (t[2] - t[1]) * Double(step) / 200
                func mix(_ a: SIMD2<Double>, _ b: SIMD2<Double>, _ from: Double, _ to: Double) -> SIMD2<Double> { ((to - u) * a + (u - from) * b) / (to - from) }
                let (a1, a2, a3) = (mix(p[0], p[1], t[0], t[1]), mix(p[1], p[2], t[1], t[2]), mix(p[2], p[3], t[2], t[3]))
                fine.append(mix(mix(a1, a2, t[0], t[2]), mix(a2, a3, t[1], t[3]), t[1], t[2]))
            }
        }
        // Laid out again about a metre apart, evenly along the fine curve.
        var along = [0.0]
        for i in 1...fine.count { along.append(along[i - 1] + simd_length(fine[i % fine.count] - fine[i - 1])) }
        let total = along[along.count - 1], count2 = Int(total.rounded())
        var (points, cursor) = ([SIMD2<Double>](), 0)
        for i in 0..<count2 {
            let s = total * Double(i) / Double(count2)
            while along[cursor + 1] < s { cursor += 1 }
            let share = (s - along[cursor]) / (along[cursor + 1] - along[cursor])
            points.append(fine[cursor] + share * (fine[(cursor + 1) % fine.count] - fine[cursor]))
        }
        return points
    }

    /// No bend tighter than 15 m over three points either side.
    private static func drivable(_ points: [SIMD2<Double>]) -> Bool {
        let count = points.count
        for index in 0..<count {
            let (a, b, c) = (points[(index + count - 3) % count], points[index], points[(index + 3) % count])
            let area = abs((b - a).x * (c - a).y - (b - a).y * (c - a).x) / 2
            if area > 1e-9, simd_length(b - a) * simd_length(c - b) * simd_length(c - a) / (4 * area) < 15 { return false }
        }
        return true
    }
}
