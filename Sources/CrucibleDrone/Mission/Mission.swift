import Foundation

/// What a drone is to do, leg by leg: go to a point, hold where it is for a while, return home — climbing first to a height
/// clear of what stands about, then over home — and land. A point is reached when the drone thinks itself within `radius` of it
/// and moving slower than `stillness`.
public struct Mission: Sendable, Equatable {
    public enum Leg: Sendable, Equatable {
        /// m in the world.
        case goTo(SIMD3<Double>)
        /// s.
        case hold(Double)
        /// m above home to return at.
        case returnHome(height: Double)
        case land
    }

    public var legs: [Leg]
    /// m and m/s.
    public var radius = 0.5
    public var stillness = 0.5

    public init(legs: [Leg]) { self.legs = legs }
}
