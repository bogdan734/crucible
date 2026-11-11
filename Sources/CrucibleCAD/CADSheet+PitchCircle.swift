import Foundation
import simd

extension CADSheet {
    /// Holes of one size at equal angles apart on one circle, as the bolts of a flange stand: the circle is drawn in centre line
    /// and sized, since the sizes of the holes alone do not say where they are. `turn` is the least angle, in radians in (-pi, pi],
    /// at which a hole stands about `centre`.
    struct BoltCircle: Equatable {
        var centre: SIMD2<Double>
        var radius: Double
        var count: Int
        var turn: Double

        /// The angles in degrees of the gaps between holes, the one nearest to `direction` (degrees) first: a leader that leaves the
        /// circle at one runs out between two holes and not across one.
        func gaps(nearest direction: Double) -> [Double] {
            let width = 360 / Double(count)
            let first = turn * 180 / .pi + width / 2
            func apart(_ angle: Double) -> Double { abs((angle - direction + 540).truncatingRemainder(dividingBy: 360) - 180) }
            return (0..<count).map { first + Double($0) * width }.sorted { apart($0) < apart($1) }
        }
    }

    /// The circle through `centres` when they stand at equal angles apart on it, `nil` for anything else: two holes, holes in a
    /// line, the corners of a rectangle (on a circle, but at two different angles apart), one hole off the circle or slid along it.
    /// The tolerances are those of a model that is drawn to a millionth of a millimetre and read back: a tenth of a thousandth of
    /// the radius off the circle, and two thousandths of a radian off the angle.
    static func boltCircle(through centres: [SIMD2<Double>]) -> BoltCircle? {
        let count = centres.count
        guard count >= 3 else { return nil }
        let centre = centres.reduce(SIMD2<Double>.zero, +) / Double(count)
        let radii = centres.map { simd_distance($0, centre) }
        let radius = radii.reduce(0, +) / Double(count)
        guard radius > 0, radii.allSatisfy({ abs($0 - radius) <= 1e-4 * radius + 1e-3 }) else { return nil }
        let angles = centres.map { atan2($0.y - centre.y, $0.x - centre.x) }.sorted()
        let width = 2 * Double.pi / Double(count)
        for (index, angle) in angles.enumerated() {
            let next = index + 1 < count ? angles[index + 1] : angles[0] + 2 * .pi
            guard abs(next - angle - width) <= 2e-3 else { return nil }
        }
        return BoltCircle(centre: centre, radius: radius, count: count, turn: angles[0])
    }
}
