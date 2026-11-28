import Foundation

/// A pack of cells in series by the generic model of Tremblay, Dessaint and Dekkiche ("A Generic Battery Model for the Dynamic
/// Simulation of Hybrid Electric Vehicles", IEEE VPPC 2007): a cell's voltage is E₀ less its polarisation K Q / (Q − it), which
/// grows as the charge it has given, it, nears its capacity Q, plus an exponential zone A e^(−B it) at the start, less the pack's
/// resistance times its current. The four constants are those that put the curve through three points of a cell's discharge
/// at its rated current: full, the end of the exponential zone, and nominal.
public struct Battery: Sendable, Equatable {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// A cell's curve at its rated current: volts when full, and the charge drawn, A·h, and volts at the end of its exponential zone
    /// and at its nominal point.
    public struct Curve: Sendable, Equatable {
        public var full: Double
        public var exponentialCharge: Double
        public var exponentialVoltage: Double
        public var nominalCharge: Double
        public var nominalVoltage: Double

        public init(full: Double, exponentialCharge: Double, exponentialVoltage: Double, nominalCharge: Double, nominalVoltage: Double) {
            (self.full, self.exponentialCharge, self.exponentialVoltage, self.nominalCharge, self.nominalVoltage) = (full, exponentialCharge, exponentialVoltage, nominalCharge, nominalVoltage)
        }
    }

    public let cells: Int
    /// A·h a cell holds, ohms of the whole pack, and the amperes its curve was taken at.
    public let capacity: Double
    public let resistance: Double
    public let ratedCurrent: Double
    /// Volts of a cell: E₀, K, A, and B per A·h.
    public let constant: Double
    public let polarisation: Double
    public let exponential: Double
    public let decay: Double
    /// A·h drawn so far.
    public private(set) var drawn = 0.0

    public init(cells: Int, capacity: Double, resistance: Double, curve: Curve, ratedCurrent: Double) throws(Problem) {
        guard cells >= 1, capacity > 0, resistance >= 0, ratedCurrent >= 0 else { throw Problem("a battery is a cell or more of a capacity above nought") }
        guard 0 < curve.exponentialCharge, curve.exponentialCharge < curve.nominalCharge, curve.nominalCharge < capacity,
            curve.full > curve.exponentialVoltage, curve.exponentialVoltage > curve.nominalVoltage
        else { throw Problem("a cell's curve falls from full through the end of its exponential zone to its nominal point, before its capacity") }
        (self.cells, self.capacity, self.resistance, self.ratedCurrent) = (cells, capacity, resistance, ratedCurrent)
        exponential = curve.full - curve.exponentialVoltage
        decay = 3 / curve.exponentialCharge
        polarisation = (curve.full - curve.nominalVoltage + exponential * (exp(-decay * curve.nominalCharge) - 1)) * (capacity - curve.nominalCharge) / curve.nominalCharge
        // The cell's own resistance is the pack's shared among its cells.
        constant = curve.full + polarisation + resistance / Double(cells) * ratedCurrent - exponential
    }

    /// A cell of lithium polymer as such cells' sheets draw it, by share of the capacity: 4.2 V full, 3.95 V when a tenth is gone,
    /// 3.7 V at nine tenths (typical figures of the chemistry, not one maker's sheet: не проверено).
    public static func lithiumPolymer(capacity: Double) -> Curve {
        Curve(full: 4.2, exponentialCharge: 0.1 * capacity, exponentialVoltage: 3.95, nominalCharge: 0.9 * capacity, nominalVoltage: 3.7)
    }

    /// Volts at the pack's terminals at `current` A, with `drawn` A·h gone.
    public func voltage(current: Double, drawn: Double? = nil) -> Double {
        let given = min(drawn ?? self.drawn, 0.999 * capacity)
        let cell = constant - polarisation * capacity / (capacity - given) + exponential * exp(-decay * given)
        return Double(cells) * cell - resistance * current
    }

    /// The share of the capacity still in it.
    public var charge: Double { 1 - drawn / capacity }

    /// Draws `current` A for `seconds`.
    public mutating func draw(_ current: Double, for seconds: Double) { drawn += current * seconds / 3600 }
}
