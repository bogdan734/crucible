import simd

/// An axis-aligned box in metres.
public struct AABB: Equatable, Sendable {
    public var min: SIMD3<Double>
    public var max: SIMD3<Double>

    public init(min: SIMD3<Double>, max: SIMD3<Double>) {
        self.min = min
        self.max = max
    }

    /// Nothing at all: the union with any box gives that box.
    public static let empty = AABB(min: SIMD3(repeating: .infinity), max: SIMD3(repeating: -.infinity))

    public var isEmpty: Bool { any(min .> max) }
    public var size: SIMD3<Double> { max - min }
    public var center: SIMD3<Double> { (min + max) / 2 }

    public func union(_ other: AABB) -> AABB {
        AABB(min: simd_min(min, other.min), max: simd_max(max, other.max))
    }

    /// The common part; empty when the boxes do not overlap.
    public func intersection(_ other: AABB) -> AABB {
        AABB(min: simd_max(min, other.min), max: simd_min(max, other.max))
    }

    public func expanded(by margin: Double) -> AABB {
        isEmpty ? self : AABB(min: min - margin, max: max + margin)
    }

    public func contains(_ point: SIMD3<Double>) -> Bool { all(point .>= min) && all(point .<= max) }

    /// The box around this box after `transform` maps each corner.
    public func mapped(_ transform: (SIMD3<Double>) -> SIMD3<Double>) -> AABB {
        guard !isEmpty else { return self }
        var result = AABB.empty
        for corner in 0..<8 {
            let point = SIMD3(
                corner & 1 == 0 ? min.x : max.x, corner & 2 == 0 ? min.y : max.y, corner & 4 == 0 ? min.z : max.z)
            let mappedPoint = transform(point)
            result = result.union(AABB(min: mappedPoint, max: mappedPoint))
        }
        return result
    }
}
