import Foundation

/// Monchick and Mason's reduced collision integrals of the Stockmayer potential (J. Chem. Phys. 35, 1676, 1961) as Cantera tabulates
/// them: Ω(2,2)* and A* = Ω(2,2)* / Ω(1,1)* against the reduced temperature T* = kT/ε at eight reduced dipoles δ* from 0 to 2.5. Each
/// temperature's row is fitted by a polynomial of degree six in δ* by least squares; three rows about T* are then read by a parabola
/// in ln T*, as Cantera reads them. A pair without a dipole reads the table's own column.
public struct ChemCollisions: Sendable, Decodable {
    public let delta: [Double]
    public let tstar22: [Double]
    public let omega22: [Double]
    public let tstar: [Double]
    public let astar: [Double]
    /// Each of the 37 temperatures' polynomial in δ*, the constant first; A*'s rows start one temperature on.
    private let omega22Fits: [[Double]]
    private let astarFits: [[Double]]

    public static let monchickMason: ChemCollisions = {
        guard let url = Bundle.module.url(forResource: "monchick_mason", withExtension: "json") else {
            preconditionFailure("monchick_mason.json is missing from CrucibleChem's resources")
        }
        do { return try JSONDecoder().decode(ChemCollisions.self, from: Data(contentsOf: url)) } catch { preconditionFailure("monchick_mason.json does not read: \(error)") }
    }()

    private enum CodingKeys: String, CodingKey { case delta, tstar22, omega22, tstar, astar }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        delta = try container.decode([Double].self, forKey: .delta)
        tstar22 = try container.decode([Double].self, forKey: .tstar22)
        omega22 = try container.decode([Double].self, forKey: .omega22)
        tstar = try container.decode([Double].self, forKey: .tstar)
        astar = try container.decode([Double].self, forKey: .astar)
        let (omega, a, d) = (omega22, astar, delta)
        omega22Fits = (0..<37).map { Self.fit(Array(omega[(8 * $0)..<(8 * $0 + 8)]), d) }
        astarFits = (0..<37).map { Self.fit(Array(a[(8 * ($0 + 1))..<(8 * ($0 + 1) + 8)]), d) }
    }

    /// Ω(2,2)* at `reduced` T* and dipole δ*.
    public func omega22(_ reduced: Double, _ dipole: Double) -> Double { read(reduced, dipole, fits: omega22Fits) { omega22[8 * $0] } }

    /// A* at `reduced` T* and dipole δ*.
    public func astar(_ reduced: Double, _ dipole: Double) -> Double { read(reduced, dipole, fits: astarFits) { astar[8 * ($0 + 1)] } }

    /// Ω(1,1)* = Ω(2,2)* / A*.
    public func omega11(_ reduced: Double, _ dipole: Double) -> Double { omega22(reduced, dipole) / astar(reduced, dipole) }

    private func read(_ reduced: Double, _ dipole: Double, fits: [[Double]], column: (Int) -> Double) -> Double {
        let above = tstar22.firstIndex { reduced < $0 } ?? 37
        var first = max(above - 1, 0)
        if first + 3 > 36 { first = 33 }
        let values = (first..<(first + 3)).map { row in dipole == 0 ? column(row) : fits[row].reversed().reduce(0) { $0 * dipole + $1 } }
        let x = (first..<(first + 3)).map { log(tstar[$0 + 1]) }
        // The parabola through the three, as Cantera's quadInterp writes it.
        let (dx21, dx32) = (x[1] - x[0], x[2] - x[1]), (dy21, dy32) = (values[1] - values[0], values[2] - values[1])
        let a = (dx21 * dy32 - dy21 * dx32) / (dx21 * (dx21 + dx32) * dx32), at = log(reduced)
        return a * (at - x[0]) * (at - x[1]) + dy21 / dx21 * (at - x[1]) + values[1]
    }

    /// The least-squares polynomial of degree six through (x, y), its coefficients from the constant up, by the normal equations.
    private static func fit(_ y: [Double], _ x: [Double]) -> [Double] {
        let degree = 6
        var matrix = (0...degree).map { i in (0...degree).map { j in x.reduce(0) { $0 + pow($1, Double(i + j)) } } }
        var right = (0...degree).map { i in zip(x, y).reduce(0) { $0 + pow($1.0, Double(i)) * $1.1 } }
        for k in 0...degree {
            let pivot = (k...degree).max { abs(matrix[$0][k]) < abs(matrix[$1][k]) } ?? k
            matrix.swapAt(k, pivot)
            right.swapAt(k, pivot)
            for i in (k + 1)..<(degree + 1) {
                let factor = matrix[i][k] / matrix[k][k]
                for j in k...degree { matrix[i][j] -= factor * matrix[k][j] }
                right[i] -= factor * right[k]
            }
        }
        var coefficients = [Double](repeating: 0, count: degree + 1)
        for i in (0...degree).reversed() {
            coefficients[i] = (right[i] - ((i + 1)..<(degree + 1)).reduce(0) { $0 + matrix[i][$1] * coefficients[$1] }) / matrix[i][i]
        }
        return coefficients
    }
}
