import Foundation

/// What a tank's surface says: its standing waves and how long they take.
extension FoamTank {
    /// m of the standing wave of `number` half waves along the tank in `depths`: the part of the surface that goes as cos(number π x / L),
    /// positive where the liquid stands higher at the left wall.
    public static func mode(_ depths: [Double], number: Int) -> Double {
        let count = Double(depths.count)
        return 2 / count * depths.enumerated().reduce(0) { $0 + $1.element * cos(Double(number) * .pi * (Double($1.offset) + 0.5) / count) }
    }

    /// s between the upward passes of `values` through their mean, on average; nil when they pass it fewer than twice.
    public static func period(times: [Double], values: [Double]) -> Double? {
        let mean = values.reduce(0, +) / Double(values.count)
        var passes: [Double] = []
        for index in values.indices.dropFirst() where values[index - 1] < mean && values[index] >= mean {
            passes.append(times[index - 1] + (times[index] - times[index - 1]) * (mean - values[index - 1]) / (values[index] - values[index - 1]))
        }
        guard let first = passes.first, let last = passes.last, passes.count >= 2 else { return nil }
        return (last - first) / Double(passes.count - 1)
    }

    /// s the standing wave of `number` half waves takes in a tank `length` m long holding `depth` m of liquid, by the linear theory of
    /// waves (Lamb, Hydrodynamics, chapter IX): ω² = g k tanh(k h) with k = number π / length.
    public static func wavePeriod(number: Int, length: Double, depth: Double, gravity: Double) -> Double {
        let k = Double(number) * .pi / length
        return 2 * .pi / (gravity * k * tanh(k * depth)).squareRoot()
    }
}
