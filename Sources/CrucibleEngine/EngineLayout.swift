import Foundation

/// How the cylinders stand on the crank: where along it, which way each one points, where its crank pin is; and when each fires.
public struct EngineLayout: Equatable, Sendable {
    public enum Kind: String, CaseIterable, Sendable { case inline, vee, boxer }

    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    public struct Cylinder: Equatable, Sendable {
        /// m along the crank from its middle.
        public var position: Double
        /// Which way the cylinder points, rad in the plane across the crank: π/2 is up.
        public var axis: Double
        /// Where its crank pin is, rad, at a crank angle of 0.
        public var pin: Double
    }

    public var kind: Kind
    public var cylinders: [Cylinder]

    /// The crank pins of an inline engine of `count`, degrees: the ones that fire it evenly and balance it best.
    private static func inlinePins(_ count: Int) -> [Double]? {
        switch count {
        case 1: [0]
        case 2: [0, 0]
        case 3: [0, 240, 120]
        case 4: [0, 180, 180, 0]
        case 5: [0, 216, 144, 72, 288]
        case 6: [0, 120, 240, 240, 120, 0]
        case 8: [0, 180, 90, 270, 270, 90, 180, 0]
        default: nil
        }
    }

    /// The usual crank of each kind: inline, vee (both banks on shared pins, a vee six on pins split for even firing at any bank angle;
    /// the two cylinders of a pin stand at the same place along the crank) or boxer (opposed pairs on pins half a turn apart).
    /// `bankAngle` is the angle between the banks of a vee, rad; `spacing` the distance between neighbouring pins or cylinders, m.
    public static func standard(_ kind: Kind, cylinders count: Int, bankAngle: Double, spacing: Double) throws(Problem) -> EngineLayout {
        let degree = Double.pi / 180, up = Double.pi / 2
        func along(_ index: Int, of total: Int) -> Double { (Double(index) - Double(total - 1) / 2) * spacing }
        switch kind {
        case .inline:
            guard let pins = inlinePins(count) else { throw Problem("an inline engine has 1 to 6 or 8 cylinders") }
            return EngineLayout(kind: kind, cylinders: pins.enumerated().map { Cylinder(position: along($0.offset, of: count), axis: up, pin: $0.element * degree) })
        case .vee:
            let pins: [Double]
            var split = 0.0
            switch count {
            case 2: pins = [0]
            case 6:
                pins = [0, 120, 240]
                // The right bank's pins lead by what makes its top dead centres fall on the left's, 120° apart.
                split = (-bankAngle).truncatingRemainder(dividingBy: 120 * degree)
                if split < 0 { split += 120 * degree }
            case 8: pins = [0, 90, 270, 180]
            case 12: pins = [0, 120, 240, 240, 120, 0]
            default: throw Problem("a vee needs an even count of 2, 6, 8 or 12 cylinders")
            }
            return EngineLayout(
                kind: kind,
                cylinders: pins.enumerated().flatMap { index, pin in
                    [
                        Cylinder(position: along(index, of: pins.count), axis: up + bankAngle / 2, pin: pin * degree),
                        Cylinder(position: along(index, of: pins.count), axis: up - bankAngle / 2, pin: pin * degree + split),
                    ]
                })
        case .boxer:
            let pins: [Double]
            switch count {
            case 2: pins = [0]
            case 4: pins = [0, 180]
            case 6: pins = [0, 120, 240]
            default: throw Problem("a boxer has 2, 4 or 6 cylinders")
            }
            return EngineLayout(
                kind: kind,
                cylinders: pins.enumerated().flatMap { index, pin in
                    [
                        Cylinder(position: along(2 * index, of: count), axis: .pi, pin: pin * degree),
                        Cylinder(position: along(2 * index + 1, of: count), axis: 0, pin: (pin + 180) * degree),
                    ]
                })
        }
    }

    /// The crank angle at which each cylinder fires, rad within the cycle of 4π, the first cylinder at its top dead centre. Each
    /// cylinder can fire at either of its two top dead centres; the choice is the one whose longest gap between firings is shortest.
    public func firingAngles() -> [Double] {
        let twoPi = 2 * Double.pi
        let centres = cylinders.map { cylinder in
            let angle = (cylinder.axis - cylinder.pin).truncatingRemainder(dividingBy: twoPi)
            return angle < 0 ? angle + twoPi : angle
        }
        var best: (gap: Double, angles: [Double]) = (.infinity, centres)
        for choice in 0..<(1 << max(cylinders.count - 1, 0)) {
            let angles = centres.enumerated().map { index, centre in index > 0 && choice & (1 << (index - 1)) != 0 ? centre + twoPi : centre }
            let sorted = angles.sorted()
            let gap = zip(sorted, sorted.dropFirst() + [sorted[0] + 2 * twoPi]).map { $1 - $0 }.max() ?? 2 * twoPi
            if gap < best.gap - 1e-12 { best = (gap, angles) }
        }
        return best.angles
    }
}
