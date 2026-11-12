import Foundation

/// How much of its room-temperature yield a material keeps when hot: a share at each temperature, a straight line between rows.
/// The values are short-time ones, from codes written for fire: a part that stays hot also creeps, which they do not count.
public struct CADHotStrength: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public var celsius: Double
        public var share: Double

        public init(celsius: Double, share: Double) {
            self.celsius = celsius
            self.share = share
        }
    }

    /// In rising order of temperature, the first at 20 °C.
    public var rows: [Row]
    /// Where the numbers come from, said with every answer that uses them.
    public var source: String

    public init(_ rows: [(celsius: Double, share: Double)], source: String) {
        self.rows = rows.map { Row(celsius: $0.celsius, share: $0.share) }
        self.source = source
    }

    /// Below this a temperature is the row's own: a kelvin read back from a node is no closer to a row than its rounding.
    private static let sameTemperature = 1e-9

    /// The share at `kelvin`: the first row's below the table, a straight line between rows, nil above the last row, where the
    /// table says nothing.
    public func share(atKelvin kelvin: Double) -> Double? {
        let celsius = kelvin - CADHeatStudy.zeroCelsius
        guard let first = rows.first, let last = rows.last, celsius <= last.celsius + Self.sameTemperature else { return nil }
        if celsius <= first.celsius { return first.share }
        for (low, high) in zip(rows, rows.dropFirst()) where celsius <= high.celsius + Self.sameTemperature {
            if abs(celsius - high.celsius) <= Self.sameTemperature { return high.share }
            return low.share + (high.share - low.share) * (celsius - low.celsius) / (high.celsius - low.celsius)
        }
        return last.share
    }
}
