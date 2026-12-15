import Foundation

extension ChemFlame.Refinement {
    /// `grid` and the unknowns `x` with a point put midway into every interval the criteria mark, or nil when none is marked or the
    /// grid would pass its most.
    func refined(_ grid: [Double], _ x: [Double], block: Int) -> (grid: [Double], x: [Double])? {
        let n = grid.count
        var marked = Set<Int>()
        // The temperature and the mass fractions; the mass flux is the same everywhere.
        for c in 0..<(block - 1) {
            var f = [Double](repeating: 0, count: n)
            for j in 0..<n { f[j] = x[j * block + c] }
            let range: Double = (f.max() ?? 0) - (f.min() ?? 0)
            guard range > significance else { continue }
            var slopes = [Double](repeating: 0, count: n - 1)
            for i in 0..<(n - 1) { slopes[i] = (f[i + 1] - f[i]) / (grid[i + 1] - grid[i]) }
            let slopeRange: Double = (slopes.max() ?? 0) - (slopes.min() ?? 0)
            for i in 0..<(n - 1) where abs(f[i + 1] - f[i]) > slope * range { marked.insert(i) }
            for j in 1..<(n - 1) where abs(slopes[j] - slopes[j - 1]) > curve * slopeRange { marked.insert(j - 1); marked.insert(j) }
        }
        for j in 1..<(n - 1) {
            let (before, after) = (grid[j] - grid[j - 1], grid[j + 1] - grid[j])
            if after > ratio * before { marked.insert(j) } else if before > ratio * after { marked.insert(j - 1) }
        }
        guard !marked.isEmpty, n + marked.count <= points else { return nil }
        var (finer, values): ([Double], [Double]) = ([], [])
        for i in 0..<n {
            finer.append(grid[i])
            values += x[(i * block)..<((i + 1) * block)]
            if marked.contains(i) {
                finer.append(0.5 * (grid[i] + grid[i + 1]))
                values += (0..<block).map { 0.5 * (x[i * block + $0] + x[(i + 1) * block + $0]) }
            }
        }
        return (finer, values)
    }
}
