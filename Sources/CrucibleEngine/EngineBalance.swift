import Foundation

/// The shaking the pistons leave on the block, first order (once a turn) and second order (twice a turn, to the first power of r/l),
/// as the largest a force or a moment about the middle of the crank reaches in a turn; counterweights and the rods' turning parts
/// are not counted.
public struct EngineBalance: Equatable, Sendable {
    /// N.
    public var primaryForce: Double
    public var secondaryForce: Double
    /// N·m.
    public var primaryMoment: Double
    public var secondaryMoment: Double

    public init(layout: EngineLayout, geometry: EngineGeometry, reciprocatingMass: Double, rpm: Double) {
        let omega = rpm * .pi / 30
        let first = reciprocatingMass * geometry.crankRadius * omega * omega
        let second = first * geometry.crankRadius / geometry.rod
        primaryForce = first * Self.amplitude(layout, order: 1, weighed: false)
        secondaryForce = second * Self.amplitude(layout, order: 2, weighed: false)
        primaryMoment = first * Self.amplitude(layout, order: 1, weighed: true)
        secondaryMoment = second * Self.amplitude(layout, order: 2, weighed: true)
    }

    /// The largest length over a turn of Σ w cos(k(θ + pin − axis)) along each axis, w being 1 or the place along the crank. Each
    /// part across the crank is the real part of e^{ikθ} P; the vector traces an ellipse whose half-length is
    /// √(½(|Px|² + |Py|²) + ½|Px² + Py²|).
    private static func amplitude(_ layout: EngineLayout, order: Double, weighed: Bool) -> Double {
        var (xr, xi, yr, yi) = (0.0, 0.0, 0.0, 0.0)
        for cylinder in layout.cylinders {
            let weight = weighed ? cylinder.position : 1, phase = order * (cylinder.pin - cylinder.axis)
            let (re, im) = (weight * cos(phase), weight * sin(phase))
            (xr, xi) = (xr + re * cos(cylinder.axis), xi + im * cos(cylinder.axis))
            (yr, yi) = (yr + re * sin(cylinder.axis), yi + im * sin(cylinder.axis))
        }
        let lengths = xr * xr + xi * xi + yr * yr + yi * yi
        let squareRe = xr * xr - xi * xi + yr * yr - yi * yi, squareIm = 2 * (xr * xi + yr * yi)
        return (max(0, (lengths + (squareRe * squareRe + squareIm * squareIm).squareRoot()) / 2)).squareRoot()
    }
}
