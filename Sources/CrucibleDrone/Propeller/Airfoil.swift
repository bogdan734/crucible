import Foundation

/// A blade's section as QPROP has it (Drela, qprop_doc.txt): lift straight in the angle of attack up to its limits, divided by
/// Prandtl and Glauert's factor for the Mach number; drag a parabola in the lift, steeper above the lift of least drag than below,
/// scaled by the Reynolds number to a power, and stalled drag on top beyond the limits. Beside QPROP's, the lift too may follow
/// the Reynolds number to a power: a thin section at the low numbers of small propellers lifts less the slower it goes.
public struct Airfoil: Sendable, Equatable {
    /// Lift at nought angle of attack, and per radian.
    public var lift: Double
    public var liftSlope: Double
    public var minimumLift: Double
    public var maximumLift: Double
    /// Drag at the lift of least drag, and how fast it grows above and below that lift.
    public var leastDrag: Double
    public var dragRiseAbove: Double
    public var dragRiseBelow: Double
    public var liftOfLeastDrag: Double
    /// The Reynolds number the drag was taken at, and the powers of the Reynolds number over it that scale drag and lift.
    public var reynolds: Double
    public var dragExponent: Double
    public var liftExponent: Double

    public init(
        lift: Double, liftSlope: Double, minimumLift: Double, maximumLift: Double, leastDrag: Double, dragRiseAbove: Double, dragRiseBelow: Double,
        liftOfLeastDrag: Double, reynolds: Double, dragExponent: Double, liftExponent: Double = 0
    ) {
        (self.lift, self.liftSlope, self.minimumLift, self.maximumLift) = (lift, liftSlope, minimumLift, maximumLift)
        (self.leastDrag, self.dragRiseAbove, self.dragRiseBelow, self.liftOfLeastDrag) = (leastDrag, dragRiseAbove, dragRiseBelow, liftOfLeastDrag)
        (self.reynolds, self.dragExponent, self.liftExponent) = (reynolds, dragExponent, liftExponent)
    }

    /// The example of QPROP's documentation, the section of a Graupner CAM 6×3 folding propeller, as it stands there.
    public static let qpropExample = Airfoil(
        lift: 0.5, liftSlope: 5.8, minimumLift: -0.3, maximumLift: 1.2, leastDrag: 0.028, dragRiseAbove: 0.05, dragRiseBelow: 0.02, liftOfLeastDrag: 0.5,
        reynolds: 70000, dragExponent: -0.7)

    /// APC's Slow Flyer propellers: QPROP's example with its lift, its drag and their Reynolds powers fitted to the UIUC database's
    /// measurements of the 10×4.7 (static and in a stream, the points with at least 40 % of the static thrust).
    public static let apcSlowFlyer = Airfoil(
        lift: 0.7, liftSlope: 5.8, minimumLift: -0.3, maximumLift: 1.2, leastDrag: 0.022, dragRiseAbove: 0.05, dragRiseBelow: 0.02, liftOfLeastDrag: 0.5,
        reynolds: 70000, dragExponent: -0.5, liftExponent: 0.2)

    /// APC's Thin Electric propellers, fitted the same way to the 10×5.
    public static let apcThinElectric = Airfoil(
        lift: 0.5, liftSlope: 5.2, minimumLift: -0.3, maximumLift: 1.2, leastDrag: 0.015, dragRiseAbove: 0.05, dragRiseBelow: 0.02, liftOfLeastDrag: 0.5,
        reynolds: 70000, dragExponent: -0.7, liftExponent: 0.2)

    /// The angle of attack, rad, at which the section lifts nothing.
    public var noLift: Double { -lift / liftSlope }

    /// Lift and drag at `alpha` rad, the Reynolds number `reynolds` and the Mach number `mach`.
    public func coefficients(alpha: Double, reynolds: Double, mach: Double) -> (lift: Double, drag: Double) {
        let scale = max(reynolds, 1000) / self.reynolds, compressed = (1 - min(mach * mach, 0.9)).squareRoot()
        let free = (lift + liftSlope * alpha) / compressed * pow(scale, liftExponent)
        let held = min(max(free, minimumLift), maximumLift)
        let rise = held > liftOfLeastDrag ? dragRiseAbove : dragRiseBelow
        // Beyond the limits the section stalls: drag grows to 2 at a right angle to the flow.
        let stalled = held != free ? 2 * pow(sin(alpha - (liftOfLeastDrag - lift) / liftSlope), 2) : 0
        return (held, (leastDrag + rise * (held - liftOfLeastDrag) * (held - liftOfLeastDrag)) * pow(scale, dragExponent) + stalled)
    }
}
