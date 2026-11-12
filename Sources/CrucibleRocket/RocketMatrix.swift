/// A small dense matrix, row by row, for the navigator's Kalman filter.
struct RocketMatrix: Equatable {
    let rows: Int
    let columns: Int
    var values: [Double]

    init(rows: Int, columns: Int, values: [Double]? = nil) {
        (self.rows, self.columns) = (rows, columns)
        self.values = values ?? [Double](repeating: 0, count: rows * columns)
    }

    static func identity(_ size: Int) -> RocketMatrix {
        var matrix = RocketMatrix(rows: size, columns: size)
        for index in 0..<size { matrix[index, index] = 1 }
        return matrix
    }

    subscript(row: Int, column: Int) -> Double {
        get { values[row * columns + column] }
        set { values[row * columns + column] = newValue }
    }

    var transposed: RocketMatrix {
        var result = RocketMatrix(rows: columns, columns: rows)
        for row in 0..<rows { for column in 0..<columns { result[column, row] = self[row, column] } }
        return result
    }

    static func * (a: RocketMatrix, b: RocketMatrix) -> RocketMatrix {
        precondition(a.columns == b.rows, "matrices of \(a.columns) columns and \(b.rows) rows do not multiply")
        var result = RocketMatrix(rows: a.rows, columns: b.columns)
        for row in 0..<a.rows {
            for inner in 0..<a.columns where a[row, inner] != 0 {
                let left = a[row, inner]
                for column in 0..<b.columns { result.values[row * b.columns + column] += left * b.values[inner * b.columns + column] }
            }
        }
        return result
    }

    static func + (a: RocketMatrix, b: RocketMatrix) -> RocketMatrix {
        RocketMatrix(rows: a.rows, columns: a.columns, values: zip(a.values, b.values).map(+))
    }

    static func - (a: RocketMatrix, b: RocketMatrix) -> RocketMatrix {
        RocketMatrix(rows: a.rows, columns: a.columns, values: zip(a.values, b.values).map(-))
    }

    /// The inverse of a square matrix by Gauss–Jordan elimination with partial pivoting.
    var inverse: RocketMatrix {
        let size = rows
        var (work, result) = (self, RocketMatrix.identity(size))
        for column in 0..<size {
            let pivot = (column..<size).max { abs(work[$0, column]) < abs(work[$1, column]) }!
            if pivot != column {
                for k in 0..<size {
                    work.values.swapAt(column * size + k, pivot * size + k)
                    result.values.swapAt(column * size + k, pivot * size + k)
                }
            }
            let scale = work[column, column]
            for k in 0..<size {
                work[column, k] /= scale
                result[column, k] /= scale
            }
            for row in 0..<size where row != column && work[row, column] != 0 {
                let factor = work[row, column]
                for k in 0..<size {
                    work[row, k] -= factor * work[column, k]
                    result[row, k] -= factor * result[column, k]
                }
            }
        }
        return result
    }
}
