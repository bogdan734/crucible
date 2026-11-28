import Foundation

/// A fixed-wing drone's shape and how the air acts on it, by the linear coefficients of flight mechanics (Etkin and Reid, Dynamics of
/// Flight, 1996): lift straight in the angle of attack with the slope Helmbold's formula gives for the wing's aspect ratio, a drag
/// polar of induced drag by Oswald's factor, and the stability and control derivatives of pitch, roll and yaw. The defaults are a
/// small electric drone of 2 m span and 2.5 kg, its derivatives of the sizes such drones have (не проверено: not one airframe's
/// measured numbers).
public struct Airframe: Sendable, Equatable {
    /// kg, and kg·m² about the body's x (forward), y (right) and z (down).
    public var mass = 2.5
    public var inertia = SIMD3<Double>(0.18, 0.16, 0.32)
    /// m², m and m of the wing; Oswald's factor; the drag at no lift; the angle of no lift, rad; the most lift before it stalls.
    public var area = 0.45
    public var span = 2.0
    public var chord = 0.225
    public var oswald = 0.8
    public var leastDrag = 0.03
    public var noLift = -0.035
    public var maximumLift = 1.3
    /// Pitch: the moment at no angle, the static margin as a share of the chord, and the derivatives by the pitch rate and the
    /// elevator, with lift's by them too.
    public var pitchMoment = 0.02
    public var staticMargin = 0.12
    public var pitchDamping = -12.0
    public var elevatorPitch = -0.9
    public var pitchLift = 4.0
    public var elevatorLift = 0.35
    /// Side force by sideslip and rudder; roll by sideslip, roll rate, yaw rate, aileron and rudder; yaw by sideslip, roll rate, yaw
    /// rate, rudder and aileron.
    public var sideslipSide = -0.35
    public var rudderSide = 0.15
    public var sideslipRoll = -0.06
    public var rollDamping = -0.45
    public var yawRoll = 0.12
    public var aileronRoll = 0.22
    public var rudderRoll = 0.01
    public var sideslipYaw = 0.07
    public var rollYaw = -0.05
    public var yawDamping = -0.12
    public var rudderYaw = -0.07
    public var aileronYaw = -0.01

    public init() {}

    /// The wing's aspect ratio, b² / S.
    public var aspectRatio: Double { span * span / area }

    /// The lift's slope per radian, by Helmbold's formula 2πA / (2 + √(A² + 4)): 2π for an endless wing, πA/2 for a short one.
    public var liftSlope: Double { 2 * .pi * aspectRatio / (2 + (aspectRatio * aspectRatio + 4).squareRoot()) }

    /// The induced drag's factor 1 / (π e A).
    public var inducedDrag: Double { 1 / (.pi * oswald * aspectRatio) }

    /// The pitch moment's slope by the angle of attack: the lift's slope times the static margin, nose down.
    public var pitchStiffness: Double { -liftSlope * staticMargin }
}
