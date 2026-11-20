import Foundation

/// A fast model of one result over a family of runs: a Gaussian process with Matérn's 5/2 kernel, a length of its own for each input,
/// a scale and a noise, fitted to the runs by their likelihood. It answers at once and says how sure it is: its spread is that of a run's
/// result there, its own doubt (small near the runs, growing between and beyond them) and the runs' scatter together.
public struct Surrogate: Sendable {
    /// Each input's least and greatest value among the runs: where the model saw data.
    public let range: [ClosedRange<Double>]

    /// The runs' inputs scaled to their range, the weights K⁻¹ y and K's Cholesky factor, by row.
    private let points: [[Double]]
    private let weights: [Double]
    private let factor: [[Double]]
    /// The kernel's lengths, in the scaled inputs, its scale and the runs' scatter, both in the scaled result.
    private let lengths: [Double]
    private let scale: Double
    private let noise: Double
    /// The result's mean and spread over the runs, by which it was scaled.
    private let centre: Double
    private let unit: Double

    /// The process that makes `data` likeliest, its lengths, scale and noise found by Nelder and Mead's simplex in their logarithms.
    public static func fit(_ data: RunDataset) throws -> Surrogate {
        let range = (0..<data.inputs.count).map { column in
            let values = data.x.map { $0[column] }
            return (values.min() ?? 0)...(values.max() ?? 0)
        }
        let points = data.x.map { row in zip(row, range).map { ($0 - $1.lowerBound) / width($1) } }
        let centre = data.y.reduce(0, +) / Double(data.y.count)
        let deviation = (data.y.map { ($0 - centre) * ($0 - centre) }.reduce(0, +) / Double(data.y.count)).squareRoot()
        let unit = deviation > 0 ? deviation : 1
        let scaled = data.y.map { ($0 - centre) / unit }
        let dimensions = data.inputs.count
        // log lengths, log scale, log noise; outside these bounds the likelihood is not looked at.
        let lower = Array(repeating: log(0.01), count: dimensions) + [log(1e-2), log(1e-8)]
        let upper = Array(repeating: log(10.0), count: dimensions) + [log(1e2), log(1.0)]
        func cost(_ parameters: [Double]) -> Double {
            guard zip(parameters, zip(lower, upper)).allSatisfy({ $0 >= $1.0 && $0 <= $1.1 }) else { return .infinity }
            let lengths = parameters[..<dimensions].map { exp($0) }, scale = exp(parameters[dimensions]), noise = exp(parameters[dimensions + 1])
            guard let factor = cholesky(covariance(points, lengths: lengths, scale: scale, noise: noise)) else { return .infinity }
            let weights = solve(factor, scaled)
            let fit = zip(scaled, weights).map { $0 * $1 }.reduce(0, +) / 2
            return fit + factor.indices.map { log(factor[$0][$0]) }.reduce(0, +)
        }
        let start = Array(repeating: log(0.3), count: dimensions) + [0, log(1e-4)]
        let best = nelderMead(cost, from: start, step: 1)
        let lengths = best[..<dimensions].map { exp($0) }, scale = exp(best[dimensions]), noise = exp(best[dimensions + 1])
        guard let factor = cholesky(covariance(points, lengths: lengths, scale: scale, noise: noise)) else {
            throw RunDataset.Failure(description: "the runs give no model: some of them may repeat with different results")
        }
        return Surrogate(
            range: range, points: points, weights: solve(factor, scaled), factor: factor, lengths: lengths, scale: scale, noise: noise, centre: centre,
            unit: unit)
    }

    /// The result at `x` in SI, the inputs in the data's order, and the spread a run's result there would have, one standard deviation.
    public func predict(_ x: [Double]) -> (mean: Double, spread: Double) {
        let point = zip(x, range).map { ($0 - $1.lowerBound) / Self.width($1) }
        let near = points.map { Self.kernel(point, $0, lengths: lengths, scale: scale) }
        let mean = zip(near, weights).map { $0 * $1 }.reduce(0, +)
        let seen = Self.forward(factor, near)
        let variance = max(scale - seen.map { $0 * $0 }.reduce(0, +), 0) + noise
        return (centre + unit * mean, unit * variance.squareRoot())
    }

    // MARK: The process's arithmetic

    /// An input's span over the runs; one where it never changed, as among a few runs picked from many.
    private static func width(_ range: ClosedRange<Double>) -> Double { range.upperBound > range.lowerBound ? range.upperBound - range.lowerBound : 1 }

    /// Matérn's 5/2 kernel between two scaled points.
    private static func kernel(_ a: [Double], _ b: [Double], lengths: [Double], scale: Double) -> Double {
        let r = zip(zip(a, b), lengths).map { pair, length in (pair.0 - pair.1) / length }.map { $0 * $0 }.reduce(0, +).squareRoot()
        let s = 5.0.squareRoot() * r
        return scale * (1 + s + s * s / 3) * exp(-s)
    }

    private static func covariance(_ points: [[Double]], lengths: [Double], scale: Double, noise: Double) -> [[Double]] {
        points.indices.map { i in points.indices.map { j in kernel(points[i], points[j], lengths: lengths, scale: scale) + (i == j ? noise : 0) } }
    }

    /// The lower triangle L with L Lᵀ = `matrix`, or nil when the matrix is not positive definite.
    private static func cholesky(_ matrix: [[Double]]) -> [[Double]]? {
        let n = matrix.count
        var factor = Array(repeating: Array(repeating: 0.0, count: n), count: n)
        for i in 0..<n {
            for j in 0...i {
                let sum = (0..<j).reduce(matrix[i][j]) { $0 - factor[i][$1] * factor[j][$1] }
                if i == j {
                    guard sum > 0 else { return nil }
                    factor[i][i] = sum.squareRoot()
                } else {
                    factor[i][j] = sum / factor[j][j]
                }
            }
        }
        return factor
    }

    /// v with L v = b.
    private static func forward(_ factor: [[Double]], _ b: [Double]) -> [Double] {
        var v = b
        for i in v.indices { v[i] = ((0..<i).reduce(v[i]) { $0 - factor[i][$1] * v[$1] }) / factor[i][i] }
        return v
    }

    /// x with L Lᵀ x = b.
    private static func solve(_ factor: [[Double]], _ b: [Double]) -> [Double] {
        var x = forward(factor, b)
        for i in x.indices.reversed() { x[i] = ((i + 1..<x.count).reduce(x[i]) { $0 - factor[$1][i] * x[$1] }) / factor[i][i] }
        return x
    }

    /// The least of `cost` found by Nelder and Mead's simplex from `start`, the first simplex `step` along each axis.
    private static func nelderMead(_ cost: ([Double]) -> Double, from start: [Double], step: Double) -> [Double] {
        var simplex = [start] + start.indices.map { axis in start.enumerated().map { $0.offset == axis ? $0.element + step : $0.element } }
        var values = simplex.map(cost)
        for _ in 0..<(400 * start.count) {
            let order = values.indices.sorted { values[$0] < values[$1] }
            (simplex, values) = (order.map { simplex[$0] }, order.map { values[$0] })
            guard values[start.count] - values[0] > 1e-10 else { break }
            let centroid = start.indices.map { axis in simplex.dropLast().map { $0[axis] }.reduce(0, +) / Double(start.count) }
            func toward(_ factor: Double) -> [Double] { zip(centroid, simplex[start.count]).map { $0 + factor * ($1 - $0) } }
            let reflected = toward(-1), reflectedValue = cost(reflected)
            if reflectedValue < values[0] {
                let expanded = toward(-2), expandedValue = cost(expanded)
                (simplex[start.count], values[start.count]) = expandedValue < reflectedValue ? (expanded, expandedValue) : (reflected, reflectedValue)
            } else if reflectedValue < values[start.count - 1] {
                (simplex[start.count], values[start.count]) = (reflected, reflectedValue)
            } else {
                let contracted = toward(0.5), contractedValue = cost(contracted)
                if contractedValue < values[start.count] {
                    (simplex[start.count], values[start.count]) = (contracted, contractedValue)
                } else {
                    for index in 1...start.count {
                        simplex[index] = zip(simplex[0], simplex[index]).map { $0 + 0.5 * ($1 - $0) }
                        values[index] = cost(simplex[index])
                    }
                }
            }
        }
        return zip(simplex, values).min { $0.1 < $1.1 }?.0 ?? start
    }
}
