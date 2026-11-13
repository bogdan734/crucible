import Foundation

/// NASA's seven-coefficient fit of an ideal gas over one or two ranges of temperature: cp/R = a1 + a2 T + a3 T² + a4 T³ + a5 T⁴,
/// h/(RT) = a1 + a2 T/2 + a3 T²/3 + a4 T³/4 + a5 T⁴/5 + a6/T, s/R = a1 ln T + a2 T + a3 T²/2 + a4 T³/3 + a5 T⁴/4 + a7. The enthalpy
/// counts the heat of formation (the elements as they stand at 298.15 K are 0), the entropy is at the standard pressure of 1 bar.
public struct NASA7: Equatable, Sendable {
    /// J/(mol K), CODATA 2018.
    public static let gasConstant = 8.314462618

    /// Where the ranges start and end, K, rising: two bounds for one range, three for two.
    public var ranges: [Double]
    /// Seven coefficients for each range, the lowest range first.
    public var coefficients: [[Double]]

    public init(ranges: [Double], coefficients: [[Double]]) {
        self.ranges = ranges
        self.coefficients = coefficients
    }

    /// The coefficients of the range `temperature` falls in; a temperature where two ranges meet takes the lower one.
    private func fit(_ temperature: Double) throws(ChemError) -> [Double] {
        guard let lowest = ranges.first, let highest = ranges.last, temperature >= lowest, temperature <= highest else {
            throw ChemError.outOfRange(temperature: temperature, lowest: ranges.first ?? .nan, highest: ranges.last ?? .nan)
        }
        let index = ranges.dropFirst().firstIndex { temperature <= $0 } ?? ranges.count - 1
        return coefficients[index - 1]
    }

    /// J/(mol K).
    public func heatCapacity(_ temperature: Double) throws(ChemError) -> Double {
        let a = try fit(temperature), t = temperature
        return Self.gasConstant * (a[0] + t * (a[1] + t * (a[2] + t * (a[3] + t * a[4]))))
    }

    /// J/mol, with the heat of formation.
    public func enthalpy(_ temperature: Double) throws(ChemError) -> Double {
        let a = try fit(temperature), t = temperature
        return Self.gasConstant * (t * (a[0] + t * (a[1] / 2 + t * (a[2] / 3 + t * (a[3] / 4 + t * a[4] / 5)))) + a[5])
    }

    /// J/(mol K) at 1 bar. A fit of six coefficients, as an estimated substance's whose entropy is not known, has none to give.
    public func entropy(_ temperature: Double) throws(ChemError) -> Double {
        let a = try fit(temperature), t = temperature
        guard a.count > 6 else { throw ChemError.noEntropy }
        return Self.gasConstant * (a[0] * log(t) + t * (a[1] + t * (a[2] / 2 + t * (a[3] / 3 + t * a[4] / 4))) + a[6])
    }

    /// J/mol at 1 bar: h − T s.
    public func gibbs(_ temperature: Double) throws(ChemError) -> Double {
        try enthalpy(temperature) - temperature * entropy(temperature)
    }
}
