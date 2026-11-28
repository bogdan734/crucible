import Foundation

/// A fixed-wing drone's autopilot, the classic loops of small drones (Beard and McLain, Small Unmanned Aircraft, 2012, ch. 6).
/// Near the height asked for, the throttle holds the airspeed and the height's error asks for a pitch; farther below it the
/// throttle is full and farther above it nought, and the pitch holds the airspeed instead — their climb, hold and descend zones,
/// so a long climb is flown at the speed asked for and not at whatever speed a pitch held for the height leaves. The elevator
/// holds the pitch, the pitch rate damping it; the heading's error asks for a bank, which the ailerons hold, the roll rate damping
/// it; the rudder holds the sideslip off, so a turn is a coordinated one — a rudder that damped the yaw would fight the turn's own
/// yaw rate and side-slip it. Each loop starts from the trim of level flight at the airspeed asked for, found again when that
/// changes; what the trim does not foresee — a turn's drag, a battery run down since — the throttle's integral takes up.
public struct WingPilot: Sendable {
    /// What to fly: m/s of airspeed, m of height, and the heading, rad clockwise from north.
    public var speed: Double
    public var height: Double
    public var heading = 0.0
    /// Pitch and bank allowed at most, rad.
    public var pitchLimit = 0.3
    public var bankLimit = 0.6
    /// m above and below the height asked for within which the throttle holds the airspeed.
    public var holdZone = 5.0
    private var trim: (speed: Double, attack: Double, controls: FixedWing.Controls)
    private var zone = Zone.hold
    /// The airspeed's miss integrated, m: the throttle's while it holds the airspeed, the pitch's while that does — the pitch's
    /// starting afresh in each zone, a climb's being no use to a descent. Neither grows while what it moves is at its stop, so
    /// neither winds up.
    private var throttleIntegral = 0.0
    private var pitchIntegral = 0.0

    public init(_ wing: FixedWing, speed: Double, height: Double) {
        (self.speed, self.height, trim) = (speed, height, Self.trim(wing, speed))
    }

    /// The controls for `wing` as it is now in `wind`, which its airspeed and sideslip are measured against, for the next `seconds`.
    public mutating func controls(for wing: FixedWing, wind: SIMD3<Double> = SIMD3(), seconds: Double) -> FixedWing.Controls {
        if trim.speed != speed { trim = Self.trim(wing, speed) }
        let s = wing.state, angles = s.angles, air = wing.air(s, trim.controls, wind: wind)
        let miss = speed - air.speed, rise = height - s.height
        let zone: Zone = rise >= holdZone ? .climb : rise <= -holdZone ? .descend : .hold
        if zone != self.zone { (self.zone, pitchIntegral) = (zone, 0) }
        let throttle: Double, nose: Double
        if zone == .hold {
            throttle = trim.controls.throttle + 0.08 * miss + 0.02 * throttleIntegral
            if (0...1).contains(throttle) { throttleIntegral += miss * seconds }
            nose = 0.04 * rise
        } else {
            nose = -0.1 * miss - 0.05 * pitchIntegral
            if abs(nose) < pitchLimit { pitchIntegral += miss * seconds }
            throttle = zone == .climb ? 1 : 0
        }
        let pitch = trim.attack + min(max(nose, -pitchLimit), pitchLimit)
        let elevator = trim.controls.elevator - 1.2 * (pitch - angles.pitch) + 0.15 * s.rates.y
        let bank = min(max(0.8 * remainder(heading - angles.heading, 2 * .pi), -bankLimit), bankLimit)
        let aileron = 0.9 * (bank - angles.roll) - 0.12 * s.rates.x
        let rudder = trim.controls.rudder - 1.0 * air.sideslip
        return FixedWing.Controls(elevator: elevator, aileron: aileron + trim.controls.aileron, rudder: rudder, throttle: throttle)
    }

    private enum Zone { case climb, hold, descend }

    private static func trim(_ wing: FixedWing, _ speed: Double) -> (speed: Double, attack: Double, controls: FixedWing.Controls) {
        let found = wing.trim(speed: speed)
        return (speed, found.attack, found.controls)
    }
}
