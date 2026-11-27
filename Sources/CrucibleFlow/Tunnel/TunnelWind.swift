import CrucibleCore
import Foundation
import simd

/// A wind that blows across the model at an angle to its x, the angle counted anticlockwise seen from above. The tunnel's own frame
/// stays along the wind: the model is turned in it instead (`ShapeCompiler.compile`, `TunnelSetup.turn`).
enum TunnelWind {
    /// The velocity of a road that moves under the model, in the tunnel's frame, for a stream of `speed`: the road runs along the
    /// model's x with the part of the wind that is along it, as it does under a car in a crosswind.
    static func road(speed: Double, angle: Double) -> SIMD3<Double> { speed * cos(angle) * SIMD3(cos(angle), -sin(angle), 0) }

    /// What a wind at an angle adds to a run's numbers: the force across the wind, N, and the force along the model's x and y; a
    /// wind along the model adds nothing.
    static func metrics(along: Double, across: Double, angle: Double) -> [String: Measured] {
        guard angle != 0 else { return [:] }
        return [
            "side": Measured(across, "N"), "forceX": Measured(along * cos(angle) - across * sin(angle), "N"),
            "forceY": Measured(along * sin(angle) + across * cos(angle), "N"),
        ]
    }
}
