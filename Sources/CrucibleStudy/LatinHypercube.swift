/// Points spread over a box so that each input's range is cut into as many strata as there are points and every stratum holds one: a
/// sample that covers every input's range evenly with few runs.
public enum LatinHypercube {
    /// `count` points in the box of `bounds`, in the order a seed fixes.
    public static func points(count: Int, bounds: [ClosedRange<Double>], seed: UInt64) -> [[Double]] {
        guard count > 0 else { return [] }
        var generator = SeededGenerator(seed: seed)
        var columns: [[Double]] = []
        for range in bounds {
            var strata = Array(0..<count)
            strata.shuffle(using: &generator)
            columns.append(strata.map { range.lowerBound + (range.upperBound - range.lowerBound) * (Double($0) + generator.uniform()) / Double(count) })
        }
        return (0..<count).map { row in columns.map { $0[row] } }
    }
}
