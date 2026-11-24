import Foundation
import simd

extension WorldRoad {
    /// How sharply the road bends, 1/m and never negative, at each point `step` m apart from its first (those `heights` gives): the
    /// curvature of the circle through the road half a `window` before the point, the point and half a `window` after it, round the
    /// loop where its ends meet; at the two ends of an open road, which lack a side, none. A narrow window shows the road's own
    /// corners, a wide one how the way bends.
    public func curvatures(step: Double, window: Double) throws -> [Double] {
        let count = Int((length / step).rounded(.down))
        var spots: [SIMD3<Double>] = []
        for index in 0..<count {
            let here = try place(at: Double(index) * step)
            spots.append(WorldEllipsoid.position(latitude: here.latitude, longitude: here.longitude, height: 0))
        }
        let reach = max(1, Int((window / step / 2).rounded())), closed = isClosed
        return spots.indices.map { index -> Double in
            guard closed || (index - reach >= 0 && index + reach < count) else { return 0 }
            let (before, after) = (spots[(index - reach + count) % count], spots[(index + reach) % count])
            let (arrival, departure) = (spots[index] - before, after - spots[index])
            let sides = simd_length(arrival) * simd_length(departure) * simd_length(after - before)
            return sides > 0 ? 2 * simd_length(simd_cross(arrival, departure)) / sides : 0
        }
    }
}
