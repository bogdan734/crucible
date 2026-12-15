import Testing

@testable import CrucibleChem

/// The block tridiagonal solver of the flame's Newton iteration, against the product it is asked to undo.
@Suite struct ChemBlockTridiagonalTests {
    private struct Dice {
        var state: UInt64 = 0x9E37_79B9_7F4A_7C15

        /// A number from -1 to 1.
        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53) * 2 - 1
        }
    }

    /// A system of random blocks and the same as one dense matrix, `emptyDiagonal` leaving the entries of the diagonal of every
    /// diagonal block at 0, so that the elimination has to swap rows.
    private static func system(count: Int, size: Int, emptyDiagonal: Bool = false) -> (system: ChemBlockTridiagonal, dense: [[Double]]) {
        var dice = Dice()
        var system = ChemBlockTridiagonal(count: count, size: size)
        var dense = [[Double]](repeating: [Double](repeating: 0, count: count * size), count: count * size)
        for i in 0..<count {
            for j in max(i - 1, 0)...min(i + 1, count - 1) {
                for r in 0..<size {
                    for c in 0..<size {
                        let value = emptyDiagonal && i == j && r == c ? 0 : dice.next()
                        system.set(value, blockRow: i, row: r, blockColumn: j, column: c)
                        dense[i * size + r][j * size + c] = value
                    }
                }
            }
        }
        return (system, dense)
    }

    private static func product(_ matrix: [[Double]], _ x: [Double]) -> [Double] {
        matrix.map { row in zip(row, x).reduce(0) { $0 + $1.0 * $1.1 } }
    }

    private static func vector(_ length: Int) -> [Double] {
        var dice = Dice(state: 12345)
        return (0..<length).map { _ in dice.next() }
    }

    @Test func aSystemSolvesToTheVectorItWasMadeFrom() throws {
        var (system, dense) = Self.system(count: 7, size: 5)
        let wanted = Self.vector(35)
        try system.factor()
        let found = system.solve(Self.product(dense, wanted))
        for (a, b) in zip(found, wanted) { #expect(abs(a - b) < 1e-9, "\(a) against \(b)") }
    }

    @Test func rowsAreSwappedWhereABlocksDiagonalIsEmpty() throws {
        var (system, dense) = Self.system(count: 5, size: 6, emptyDiagonal: true)
        let wanted = Self.vector(30)
        try system.factor()
        let found = system.solve(Self.product(dense, wanted))
        for (a, b) in zip(found, wanted) { #expect(abs(a - b) < 1e-9, "\(a) against \(b)") }
    }

    @Test func aDiagonalAddedBeforeTheFactoringIsPartOfTheSystem() throws {
        var (system, dense) = Self.system(count: 4, size: 3)
        let shift = Self.vector(12).map { 2 + $0 }
        for i in 0..<12 { dense[i][i] += shift[i] }
        system.addToDiagonal(shift)
        let wanted = Self.vector(12)
        try system.factor()
        let found = system.solve(Self.product(dense, wanted))
        for (a, b) in zip(found, wanted) { #expect(abs(a - b) < 1e-9, "\(a) against \(b)") }
    }

    @Test func aSingularSystemIsRefused() {
        var system = ChemBlockTridiagonal(count: 3, size: 2)
        #expect(throws: ChemError.self) { try system.factor() }
    }
}
