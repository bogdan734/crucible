import Foundation

/// An array of cells that multiplies two matrices of whole numbers, the heart of an accelerator for neural networks. The first
/// matrix's rows come in at the left edge and pass a cell to the right each cycle; the second's columns come in at the top and
/// pass a cell down. A cell multiplies the two numbers passing through it and adds the product to its own sum. Row i starts i
/// cycles late and column j starts j cycles late, so that the k-th number of row i and the k-th of column j meet in cell (i, j),
/// at cycle i + j + k, and the cell's sum ends as the product's number in row i and column j.
///
/// The numbers are of 8 bits and the sums of 32, which wrap as a register does. A product with more rows or columns than the
/// array has cells along its side is made block by block. With a memory, a step waits until the numbers it takes in have come,
/// at so many bytes a cycle, and a block's sums go back to the memory at the same rate; without one, the cycles are the array's
/// steps alone.
public struct SystolicArray: Sendable, Equatable {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    public struct Run: Sendable, Equatable {
        public var product: [[Int32]]
        /// Clock cycles from the first number in to the last sum out.
        public var cycles: Int
        /// The products the answer is made of: its rows, times the numbers summed for each, times its columns.
        public var multiplies: Int
        /// Bytes moved from the memory and back: each block's numbers, of a byte, and its sums, of four.
        public var bytes: Int

        /// Products a cycle, and products to each byte moved.
        public var rate: Double { Double(multiplies) / Double(cycles) }
        public var intensity: Double { Double(multiplies) / Double(bytes) }
    }

    /// Cells along a side.
    public let size: Int
    /// Bytes the memory hands over or takes back in a cycle; nil for an array alone.
    public let bandwidth: Int?

    public init(size: Int, bandwidth: Int? = nil) throws(Problem) {
        guard size >= 1 else { throw Problem("an array has a cell or more along its side, not \(size)") }
        if let bandwidth, bandwidth < 1 { throw Problem("a memory moves a byte or more a cycle, not \(bandwidth)") }
        (self.size, self.bandwidth) = (size, bandwidth)
    }

    /// The most the array does in a cycle, a product in every cell, and what its memory lets it do.
    public var roofline: Roofline { Roofline(peak: Double(size * size), bandwidth: bandwidth.map { Double($0) } ?? .infinity) }

    /// The product of `a` and `b`, a row of `a` being as long as `b` has rows.
    public func multiply(_ a: [[Int8]], _ b: [[Int8]]) throws(Problem) -> Run {
        guard let inner = a.first?.count, inner > 0, a.allSatisfy({ $0.count == inner }) else { throw Problem("the first matrix is no rectangle of numbers") }
        guard let columns = b.first?.count, columns > 0, b.allSatisfy({ $0.count == columns }) else { throw Problem("the second matrix is no rectangle of numbers") }
        guard b.count == inner else { throw Problem("rows of \(inner) numbers cannot be multiplied by a matrix of \(b.count) rows") }
        var run = Run(product: [[Int32]](repeating: [Int32](repeating: 0, count: columns), count: a.count), cycles: 0, multiplies: a.count * inner * columns, bytes: 0)
        for top in stride(from: 0, to: a.count, by: size) {
            for left in stride(from: 0, to: columns, by: size) {
                let rows = top..<min(top + size, a.count), across = left..<min(left + size, columns)
                let block = block(a, rows: rows, b, columns: across)
                for (index, row) in rows.enumerated() { run.product[row].replaceSubrange(across, with: block.sums[index]) }
                run.cycles += block.cycles
                run.bytes += block.bytes
            }
        }
        return run
    }

    /// One block of the product, no taller or wider than the array, cycle by cycle: the cells' sums, and the cycles and bytes taken.
    private func block(_ a: [[Int8]], rows: Range<Int>, _ b: [[Int8]], columns: Range<Int>) -> (sums: [[Int32]], cycles: Int, bytes: Int) {
        let (tall, wide, inner) = (rows.count, columns.count, b.count)
        // What each cell holds: the number that came from its left, the number that came from above, and its sum.
        var passing = [[Int8]](repeating: [Int8](repeating: 0, count: wide), count: tall), falling = passing
        var sums = [[Int32]](repeating: [Int32](repeating: 0, count: wide), count: tall)
        var cycles = 0, asked = 0
        // The last two numbers meet in the far corner at step tall + wide + inner − 3, counting from nought.
        for step in 0..<(tall + wide + inner - 2) {
            for i in 0..<tall {
                for j in stride(from: wide - 1, to: 0, by: -1) { passing[i][j] = passing[i][j - 1] }
                let enters = 0..<inner ~= step - i
                passing[i][0] = enters ? a[rows.lowerBound + i][step - i] : 0
                asked += enters ? 1 : 0
            }
            for j in 0..<wide {
                for i in stride(from: tall - 1, to: 0, by: -1) { falling[i][j] = falling[i - 1][j] }
                let enters = 0..<inner ~= step - j
                falling[0][j] = enters ? b[step - j][columns.lowerBound + j] : 0
                asked += enters ? 1 : 0
            }
            for i in 0..<tall { for j in 0..<wide { sums[i][j] &+= Int32(passing[i][j]) * Int32(falling[i][j]) } }
            // With a memory, the step is done no sooner than its numbers have all come.
            cycles = bandwidth.map { max(cycles + 1, (asked + $0 - 1) / $0) } ?? cycles + 1
        }
        let out = 4 * tall * wide
        if let bandwidth { cycles += (out + bandwidth - 1) / bandwidth }
        return (sums, cycles, asked + out)
    }
}
