import Foundation

/// Linear equations with a full matrix, solved by elimination. At each column the row is brought up whose entry is the largest
/// beside the largest entry its own row began with, so that equations in siemens and equations in ones are weighed alike.
enum LinearSystem {
    /// The unknowns, or nil when the equations have no answer or more than one.
    static func solve(_ matrix: [[Double]], _ right: [Double]) -> [Double]? {
        var (rows, sides) = (matrix, right)
        // A row of noughts weighs nothing at all, which is no number, and so is never brought up: its column finds no row.
        var scales = rows.map { $0.map { abs($0) }.max() ?? 0 }
        let count = sides.count
        for column in 0..<count {
            let best = (column..<count).max { abs(rows[$0][column]) / scales[$0] < abs(rows[$1][column]) / scales[$1] } ?? column
            guard abs(rows[best][column]) / scales[best] > 1e-13 else { return nil }
            rows.swapAt(column, best)
            sides.swapAt(column, best)
            scales.swapAt(column, best)
            for row in (column + 1)..<count {
                let factor = rows[row][column] / rows[column][column]
                for entry in column..<count { rows[row][entry] -= factor * rows[column][entry] }
                sides[row] -= factor * sides[column]
            }
        }
        var unknowns = [Double](repeating: 0, count: count)
        for row in stride(from: count - 1, through: 0, by: -1) {
            unknowns[row] = ((row + 1)..<count).reduce(sides[row]) { $0 - rows[row][$1] * unknowns[$1] } / rows[row][row]
        }
        return unknowns
    }
}
