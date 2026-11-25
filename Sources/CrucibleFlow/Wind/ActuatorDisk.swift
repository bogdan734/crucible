import Foundation

/// A propeller's or a fan's disk by Rankine and Froude's momentum theory: a thin disk that pushes the air through it with the same
/// pressure all over, without friction or swirl. SI: N, m², kg/m³, m/s.
public struct ActuatorDisk: Sendable, Equatable {
    public let thrust: Double
    public let area: Double
    public let density: Double
    /// The stream's speed toward the disk far ahead of it; 0 in still air.
    public let speed: Double

    public init(thrust: Double, area: Double, density: Double, speed: Double) {
        (self.thrust, self.area, self.density, self.speed) = (thrust, area, density, speed)
    }

    /// Pa across the disk.
    public var pressureJump: Double { thrust / area }

    /// m/s the air has gained when it reaches the disk: half of what it gains in all.
    public var induced: Double { -speed / 2 + (speed * speed / 4 + thrust / (2 * density * area)).squareRoot() }

    /// m/s through the disk, and far behind it, where the pressure is the stream's again.
    public var through: Double { speed + induced }
    public var wake: Double { speed + 2 * induced }

    /// W the disk gives the air.
    public var power: Double { thrust * through }

    /// m² of the stream far behind: what passes the disk, squeezed as it speeds up.
    public var wakeArea: Double { wake > 0 ? area * through / wake : area }
}
