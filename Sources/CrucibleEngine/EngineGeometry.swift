import Foundation

/// One cylinder's slider-crank: bore, stroke and rod in metres, angles in radians from top dead centre.
public struct EngineGeometry: Equatable, Sendable {
    public var bore: Double
    public var stroke: Double
    /// Centre to centre.
    public var rod: Double
    public var compressionRatio: Double

    public init(bore: Double, stroke: Double, rod: Double, compressionRatio: Double) {
        self.bore = bore
        self.stroke = stroke
        self.rod = rod
        self.compressionRatio = compressionRatio
    }

    public var crankRadius: Double { stroke / 2 }
    public var pistonArea: Double { .pi / 4 * bore * bore }
    /// Swept volume of the cylinder, m³.
    public var displacement: Double { pistonArea * stroke }
    /// The volume left at top dead centre, m³.
    public var clearance: Double { displacement / (compressionRatio - 1) }

    /// How far the piston is below top dead centre, m.
    public func travel(at angle: Double) -> Double {
        let a = crankRadius, s = sin(angle)
        return rod + a - (a * cos(angle) + (rod * rod - a * a * s * s).squareRoot())
    }

    /// m³.
    public func volume(at angle: Double) -> Double { clearance + pistonArea * travel(at: angle) }

    /// dV/dθ, m³ per radian of crank.
    public func volumeRate(at angle: Double) -> Double {
        let a = crankRadius, s = sin(angle)
        return pistonArea * a * s * (1 + a * cos(angle) / (rod * rod - a * a * s * s).squareRoot())
    }

    /// m² of wall the gas touches: head and piston crown taken flat, and the liner down to the piston.
    public func wallArea(at angle: Double) -> Double {
        2 * pistonArea + .pi * bore * (travel(at: angle) + clearance / pistonArea)
    }

    /// m/s, away from the head when positive.
    public func pistonSpeed(at angle: Double, rpm: Double) -> Double { volumeRate(at: angle) / pistonArea * rpm * .pi / 30 }

    /// 2 S N / 60, m/s.
    public func meanPistonSpeed(rpm: Double) -> Double { 2 * stroke * rpm / 60 }

    /// What keeps the crank from turning; nil when it can.
    public func problem() -> String? {
        if !(bore > 0 && stroke > 0) { return "bore and stroke must be above 0" }
        if !(rod > crankRadius) { return "the rod must be longer than half the stroke" }
        if !(compressionRatio > 1) { return "the compression ratio must be above 1" }
        return nil
    }
}
