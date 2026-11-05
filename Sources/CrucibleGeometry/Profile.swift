import Foundation
import simd

/// Sketch outlines as the shaders read them: closed, without repeated points, at most `capacity` points.
public enum Profile {
    public static let capacity = 256

    /// Drops repeated and closing points; with `smooth` the corners become a closed Catmull–Rom curve through them.
    public static func prepared(_ points: [SIMD2<Double>], smooth: Bool) -> [SIMD2<Double>] {
        var clean: [SIMD2<Double>] = []
        for point in points where clean.last.map({ simd_distance($0, point) > 1e-9 }) ?? true { clean.append(point) }
        if clean.count > 1, simd_distance(clean[0], clean[clean.count - 1]) <= 1e-9 { clean.removeLast() }
        guard smooth, clean.count >= 3 else { return Array(clean.prefix(capacity)) }
        let n = clean.count
        let steps = Swift.max(1, capacity / n)
        var curve: [SIMD2<Double>] = []
        for i in 0..<n {
            let p0 = clean[(i + n - 1) % n]
            let p1 = clean[i]
            let p2 = clean[(i + 1) % n]
            let p3 = clean[(i + 2) % n]
            for step in 0..<steps {
                let t = Double(step) / Double(steps)
                let a = 2 * p1
                let b = p2 - p0
                let c = 2 * p0 - 5 * p1 + 4 * p2 - p3
                let d = 3 * p1 - p0 - 3 * p2 + p3
                curve.append(0.5 * (a + b * t + c * (t * t) + d * (t * t * t)))
            }
        }
        return Array(curve.prefix(capacity))
    }

    /// A regular polygon with its corners on the circle of `circumradius` around `center`, the first at `rotation`
    /// radians from +x. With many sides it is a circle.
    public static func regularPolygon(center: SIMD2<Double>, sides: Int, circumradius: Double, rotation: Double = 0) -> [SIMD2<Double>] {
        (0..<sides).map { corner in
            let angle = rotation + 2 * Double.pi * Double(corner) / Double(sides)
            return center + circumradius * SIMD2(cos(angle), sin(angle))
        }
    }

    /// `count` points evenly spaced along the closed outline, starting at its first point.
    public static func resampled(_ points: [SIMD2<Double>], count: Int) -> [SIMD2<Double>] {
        guard points.count >= 2, count > 0 else { return points }
        var lengths: [Double] = [0]
        for i in 0..<points.count {
            lengths.append(lengths[i] + simd_distance(points[i], points[(i + 1) % points.count]))
        }
        let total = lengths[points.count]
        guard total > 0 else { return Array(repeating: points[0], count: count) }
        var result: [SIMD2<Double>] = []
        var segment = 0
        for k in 0..<count {
            let target = total * Double(k) / Double(count)
            while lengths[segment + 1] < target { segment += 1 }
            let span = lengths[segment + 1] - lengths[segment]
            let t = span > 0 ? (target - lengths[segment]) / span : 0
            result.append(simd_mix(points[segment], points[(segment + 1) % points.count], SIMD2(repeating: t)))
        }
        return result
    }
}
