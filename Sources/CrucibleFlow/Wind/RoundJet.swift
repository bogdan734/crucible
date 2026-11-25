import Foundation

/// A round jet of air into still air, far enough from its nozzle to have forgotten it: the axis speed falls as one over the
/// distance and the jet widens in proportion to it. The two constants are measured: Hussein, Capp and George 1994 by laser Doppler
/// (`Validation/refs/round_jet.json`); other measurements have 5.9 and 6.06 for the first, 0.096 and 0.102 for the second.
public struct RoundJet: Sendable, Equatable {
    public static let decay = 5.8
    public static let spread = 0.094

    /// m and m/s at the nozzle.
    public let diameter: Double
    public let speed: Double

    public init(diameter: Double, speed: Double) { (self.diameter, self.speed) = (diameter, speed) }

    /// m/s on the axis `distance` from the nozzle: the nozzle's own while the formula would give more.
    public func axisSpeed(at distance: Double) -> Double {
        distance > Self.decay * diameter ? speed * Self.decay * diameter / distance : speed
    }

    /// m from the axis to where the speed is half the axis's; no less than the nozzle's radius.
    public func halfWidth(at distance: Double) -> Double { max(diameter / 2, Self.spread * distance) }
}
