import Foundation

/// The wind over level ground in a neutral atmosphere, by Richards and Hoxey (1993): the speed grows with the logarithm of the
/// height, and the turbulence that keeps it so goes with it. The constants are Hargreaves and Wright's (2007), with which the
/// k-ε model holds the profile along an empty fetch.
public struct WindProfile: Sendable, Equatable {
    public static let kappa = 0.4
    public static let cMu = 0.09

    /// m/s at `height` m above the ground, whose roughness length is `roughness` m.
    public let speed: Double
    public let height: Double
    public let roughness: Double

    public init(speed: Double, height: Double, roughness: Double) { (self.speed, self.height, self.roughness) = (speed, height, roughness) }

    /// The friction velocity u*, m/s.
    public var friction: Double { speed * Self.kappa / log((height + roughness) / roughness) }

    public func speed(at height: Double) -> Double { friction / Self.kappa * log((height + roughness) / roughness) }

    /// The turbulent kinetic energy, m²/s², the same at every height; and its dissipation at one, m²/s³.
    public var energy: Double { friction * friction / Self.cMu.squareRoot() }

    public func dissipation(at height: Double) -> Double { friction * friction * friction / (Self.kappa * (height + roughness)) }
}
