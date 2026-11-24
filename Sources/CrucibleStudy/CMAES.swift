import Foundation

/// The covariance matrix adaptation evolution strategy (Hansen, "The CMA Evolution Strategy: A Tutorial"): a search for the least of a
/// function that keeps a normal distribution over the box, its centre drawn to where the best of each generation were and its shape
/// to the directions that paid, with no derivative asked of the function. The search runs in the unit box (each input's range scaled
/// to 0...1) and never asks the function a point outside the bounds: a sample past an edge is folded back in.
public struct CMAES: Sendable {
    public struct Result: Sendable, Equatable {
        /// The least value asked, and where.
        public let point: [Double]
        public let value: Double
        public let evaluations: Int
    }

    private let bounds: [ClosedRange<Double>]
    private let seed: UInt64
    private let population: Int?
    private let spread: Double

    /// `population` points a generation (4 + 3 ln n when not given: a bigger one finds the floor among many hills), the first
    /// distribution's spread `spread` of the box.
    public init(bounds: [ClosedRange<Double>], seed: UInt64, population: Int? = nil, spread: Double = 0.3) {
        (self.bounds, self.seed, self.population, self.spread) = (bounds, seed, population, spread)
    }

    /// The least of `function` found from `start` within `budget` evaluations of it, `start` the first of them.
    public func minimize(from start: [Double], budget: Int, _ function: ([Double]) throws -> Double) rethrows -> Result {
        let count = bounds.count
        func real(_ unit: [Double]) -> [Double] { zip(unit, bounds).map { $1.lowerBound + $0 * ($1.upperBound - $1.lowerBound) } }
        var mean = zip(start, bounds).map { (value: Double, range: ClosedRange<Double>) -> Double in
            let width = range.upperBound - range.lowerBound
            return width > 0 ? min(1, max(0, (value - range.lowerBound) / width)) : 0
        }
        var best = (point: real(mean), value: try function(real(mean))), evaluations = 1
        guard count > 0 else { return Result(point: best.point, value: best.value, evaluations: evaluations) }
        let size = population ?? 4 + Int(3 * log(Double(count))), parents = size / 2
        let raw = (1...parents).map { log(Double(parents) + 0.5) - log(Double($0)) }
        let weights = raw.map { $0 / raw.reduce(0, +) }
        let effective = 1 / weights.reduce(0) { $0 + $1 * $1 }, n = Double(count)
        let pathRate = (effective + 2) / (n + effective + 5), damping = 1 + 2 * max(0, ((effective - 1) / (n + 1)).squareRoot() - 1) + pathRate
        let covarianceRate = (4 + effective / n) / (n + 4 + 2 * effective / n), rankOne = 2 / ((n + 1.3) * (n + 1.3) + effective)
        let rankMu = min(1 - rankOne, 2 * (effective - 2 + 1 / effective) / ((n + 2) * (n + 2) + effective)), expected = n.squareRoot() * (1 - 1 / (4 * n) + 1 / (21 * n * n))
        var generator = SeededGenerator(seed: seed)
        var step = spread, generation = 0
        var covariance = (0..<count).map { row in (0..<count).map { $0 == row ? 1.0 : 0.0 } }
        var (pathStep, pathShape) = (Array(repeating: 0.0, count: count), Array(repeating: 0.0, count: count))
        while evaluations + size <= budget {
            let (axes, variances) = Self.eigen(covariance)
            let roots = variances.map { max($0, 1e-300).squareRoot() }
            guard step * (roots.max() ?? 0) > 1e-14, (roots.max() ?? 0) / max(roots.min() ?? 1, 1e-300) < 1e7 else { break }
            var sampled: [(unit: [Double], shift: [Double], value: Double)] = []
            for _ in 0..<size {
                let draw = (0..<count).map { roots[$0] * generator.gaussian() }
                let moved = (0..<count).map { row in mean[row] + step * (0..<count).reduce(0) { $0 + axes[row][$1] * draw[$1] } }
                let inside = moved.map(Self.folded)
                let value = try function(real(inside))
                evaluations += 1
                if value < best.value { best = (real(inside), value) }
                sampled.append((inside, zip(inside, mean).map { ($0 - $1) / step }, value))
            }
            sampled.sort { $0.value < $1.value }
            let shift = (0..<count).map { column in (0..<parents).reduce(0) { $0 + weights[$1] * sampled[$1].shift[column] } }
            mean = zip(mean, shift).map { $0 + step * $1 }
            // C^(-1/2) shift: into the axes, scaled by the roots, and back.
            let inAxes = (0..<count).map { column in (0..<count).reduce(0) { $0 + axes[$1][column] * shift[$1] } / roots[column] }
            let whitened = (0..<count).map { row in (0..<count).reduce(0) { $0 + axes[row][$1] * inAxes[$1] } }
            let stepFactor = (pathRate * (2 - pathRate) * effective).squareRoot()
            pathStep = (0..<count).map { (1 - pathRate) * pathStep[$0] + stepFactor * whitened[$0] }
            let length = pathStep.reduce(0) { $0 + $1 * $1 }.squareRoot()
            generation += 1
            let steady = length / (1 - pow(1 - pathRate, 2 * Double(generation))).squareRoot() / expected < 1.4 + 2 / (n + 1) ? 1.0 : 0.0
            let shapeFactor = steady * (covarianceRate * (2 - covarianceRate) * effective).squareRoot()
            pathShape = (0..<count).map { (1 - covarianceRate) * pathShape[$0] + shapeFactor * shift[$0] }
            let correction = (1 - steady) * covarianceRate * (2 - covarianceRate)
            covariance = (0..<count).map { row in
                (0..<count).map { column in
                    let kept = (1 - rankOne - rankMu) * covariance[row][column]
                    let one = rankOne * (pathShape[row] * pathShape[column] + correction * covariance[row][column])
                    let many = rankMu * (0..<parents).reduce(0) { $0 + weights[$1] * sampled[$1].shift[row] * sampled[$1].shift[column] }
                    return kept + one + many
                }
            }
            step *= exp(pathRate / damping * (length / expected - 1))
        }
        return Result(point: best.point, value: best.value, evaluations: evaluations)
    }

    /// A coordinate folded back into 0...1 as light is by two mirrors.
    private static func folded(_ value: Double) -> Double {
        let wrapped = value.truncatingRemainder(dividingBy: 2)
        let positive = wrapped < 0 ? wrapped + 2 : wrapped
        return positive > 1 ? 2 - positive : positive
    }

    /// The eigenvectors (the columns of the first answer) and eigenvalues of a symmetric matrix, by Jacobi's rotations.
    private static func eigen(_ matrix: [[Double]]) -> (vectors: [[Double]], values: [Double]) {
        let count = matrix.count
        var work = matrix
        var vectors = (0..<count).map { row in (0..<count).map { $0 == row ? 1.0 : 0.0 } }
        for _ in 0..<50 {
            var off = 0.0
            for row in 0..<count { for column in (row + 1)..<max(count, row + 1) { off += work[row][column] * work[row][column] } }
            if off < 1e-30 { break }
            for row in 0..<count {
                for column in (row + 1)..<max(count, row + 1) where abs(work[row][column]) > 1e-300 {
                    let theta = (work[column][column] - work[row][row]) / (2 * work[row][column])
                    let tangent = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
                    let cosine = 1 / (tangent * tangent + 1).squareRoot(), sine = tangent * cosine
                    for index in 0..<count {
                        let (first, second) = (work[index][row], work[index][column])
                        work[index][row] = cosine * first - sine * second
                        work[index][column] = sine * first + cosine * second
                    }
                    for index in 0..<count {
                        let (first, second) = (work[row][index], work[column][index])
                        work[row][index] = cosine * first - sine * second
                        work[column][index] = sine * first + cosine * second
                    }
                    for index in 0..<count {
                        let (first, second) = (vectors[index][row], vectors[index][column])
                        vectors[index][row] = cosine * first - sine * second
                        vectors[index][column] = sine * first + cosine * second
                    }
                }
            }
        }
        return (vectors, (0..<count).map { work[$0][$0] })
    }
}
