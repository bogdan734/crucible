import Foundation

/// A block tridiagonal linear system, `count` block rows of blocks `size` × `size`, solved by Gaussian elimination one block row
/// after the next, as the equations of a flame on a grid are coupled only to their neighbours: row j is Lⱼ xⱼ₋₁ + Dⱼ xⱼ + Uⱼ xⱼ₊₁.
/// Each diagonal block, after what the row above takes from it, is factored with partial pivoting among its own rows.
struct ChemBlockTridiagonal: Sendable {
    let count: Int, size: Int

    /// Every block of the lower, then the diagonal, then the upper ones, each row-major. Once factored, the diagonal ones hold the
    /// LU of Dⱼ and the upper ones Dⱼ⁻¹ Uⱼ.
    private var blocks: [Double]
    /// Of each diagonal block, the row each step of its elimination swapped with.
    private var swaps: [Int]
    private var isFactored = false

    init(count: Int, size: Int) {
        (self.count, self.size) = (count, size)
        blocks = [Double](repeating: 0, count: 3 * count * size * size)
        swaps = [Int](repeating: 0, count: count * size)
    }

    /// Sets the entry at row `row` of block row `blockRow` and column `column` of block column `blockColumn`, which is the same as
    /// the block row or one beside it.
    mutating func set(_ value: Double, blockRow: Int, row: Int, blockColumn: Int, column: Int) {
        precondition(!isFactored && abs(blockRow - blockColumn) <= 1, "only an unfactored system's three bands can be written")
        blocks[offset(blockRow, blockColumn) + row * size + column] = value
    }

    /// Adds `values[i * size + r]` to the diagonal of row `r` of block row `i`.
    mutating func addToDiagonal(_ values: [Double]) {
        precondition(!isFactored, "an unfactored system's diagonal can be added to")
        for i in 0..<count { for r in 0..<size { blocks[offset(i, i) + r * size + r] += values[i * size + r] } }
    }

    /// Factors the system in place; it throws when a diagonal block, after elimination, has no pivot.
    mutating func factor() throws(ChemError) {
        let (n, b, square) = (count, size, size * size)
        var singular = false
        var swapped = swaps
        blocks.withUnsafeMutableBufferPointer { buffer in
            swapped.withUnsafeMutableBufferPointer { order in
                let lower = buffer.baseAddress!, diagonal = lower + n * square, upper = diagonal + n * square
                for j in 0..<n {
                    let d = diagonal + j * square, steps = order.baseAddress! + j * b
                    if j > 0 {
                        // Dⱼ −= Lⱼ (Dⱼ₋₁⁻¹ Uⱼ₋₁)
                        let l = lower + j * square, z = upper + (j - 1) * square
                        for r in 0..<b { for k in 0..<b where l[r * b + k] != 0 { Self.subtract(l[r * b + k], row: z + k * b, from: d + r * b, width: b) } }
                    }
                    for k in 0..<b {
                        var pivot = k
                        for r in (k + 1)..<b where abs(d[r * b + k]) > abs(d[pivot * b + k]) { pivot = r }
                        steps[k] = pivot
                        guard abs(d[pivot * b + k]) > 0 else { singular = true; return }
                        if pivot != k { for c in 0..<b { Swift.swap(&d[k * b + c], &d[pivot * b + c]) } }
                        for r in (k + 1)..<b {
                            let factor = d[r * b + k] / d[k * b + k]
                            d[r * b + k] = factor
                            if factor != 0 { for c in (k + 1)..<b { d[r * b + c] -= factor * d[k * b + c] } }
                        }
                    }
                    if j < n - 1 { Self.eliminate(d, steps, rows: upper + j * square, width: b, columns: b) }
                }
            }
        }
        if singular { throw ChemError.noFlame("a block of the Jacobian is singular") }
        swaps = swapped
        isFactored = true
    }

    /// The solution of the system for `right`, once it is factored.
    func solve(_ right: [Double]) -> [Double] {
        precondition(isFactored, "a system is factored before it is solved")
        let (n, b, square) = (count, size, size * size)
        var x = right
        blocks.withUnsafeBufferPointer { buffer in
            swaps.withUnsafeBufferPointer { order in
                x.withUnsafeMutableBufferPointer { values in
                    let lower = buffer.baseAddress!, diagonal = lower + n * square, upper = diagonal + n * square
                    for j in 0..<n {
                        let part = values.baseAddress! + j * b
                        if j > 0 {
                            let l = lower + j * square, before = values.baseAddress! + (j - 1) * b
                            for r in 0..<b { for k in 0..<b { part[r] -= l[r * b + k] * before[k] } }
                        }
                        Self.eliminate(diagonal + j * square, order.baseAddress! + j * b, rows: part, width: b, columns: 1)
                    }
                    for j in stride(from: n - 2, through: 0, by: -1) {
                        let z = upper + j * square, part = values.baseAddress! + j * b, after = values.baseAddress! + (j + 1) * b
                        for r in 0..<b { for k in 0..<b { part[r] -= z[r * b + k] * after[k] } }
                    }
                }
            }
        }
        return x
    }

    /// Where the block of row `i` against column `j` starts.
    private func offset(_ i: Int, _ j: Int) -> Int { (j - i + 1) * count * size * size + i * size * size }

    /// row r of `target` −= factor × `row`.
    private static func subtract(_ factor: Double, row: UnsafeMutablePointer<Double>, from target: UnsafeMutablePointer<Double>, width: Int) {
        for c in 0..<width { target[c] -= factor * row[c] }
    }

    /// Replaces `rows`, `width` rows of `columns` entries, by the solution of (LU) X = P `rows` for the block `lu` factored with the
    /// swaps `steps`.
    private static func eliminate(_ lu: UnsafePointer<Double>, _ steps: UnsafePointer<Int>, rows: UnsafeMutablePointer<Double>, width b: Int, columns: Int) {
        for k in 0..<b where steps[k] != k { for c in 0..<columns { Swift.swap(&rows[k * columns + c], &rows[steps[k] * columns + c]) } }
        for r in 1..<b { for k in 0..<r where lu[r * b + k] != 0 { for c in 0..<columns { rows[r * columns + c] -= lu[r * b + k] * rows[k * columns + c] } } }
        for r in stride(from: b - 1, through: 0, by: -1) {
            for k in (r + 1)..<b where lu[r * b + k] != 0 { for c in 0..<columns { rows[r * columns + c] -= lu[r * b + k] * rows[k * columns + c] } }
            for c in 0..<columns { rows[r * columns + c] /= lu[r * b + r] }
        }
    }
}
