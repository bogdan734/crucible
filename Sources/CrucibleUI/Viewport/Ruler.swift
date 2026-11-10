import simd

/// A distance measured between two points clicked on the model, world metres. It has no point until the first click, one
/// after it and two after the second; a click after that starts a new measurement.
public struct Ruler: Equatable, Sendable {
    public private(set) var points: [SIMD3<Float>] = []

    public init() {}

    public mutating func place(_ point: SIMD3<Float>) {
        points = points.count == 2 ? [point] : points + [point]
    }

    /// From the first point to the second.
    public var delta: SIMD3<Double>? {
        guard points.count == 2 else { return nil }
        return SIMD3<Double>(points[1]) - SIMD3<Double>(points[0])
    }

    public var distance: Double? { delta.map { simd_length($0) } }
}
