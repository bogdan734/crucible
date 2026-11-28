import Foundation
import Testing

@testable import CrucibleCircuit

/// The array of multiplying cells: its products, the cycles they take, and its pace against its roofline.
@Suite struct SystolicArrayTests {
    /// The product summed straight, as its definition has it.
    private func straight(_ a: [[Int8]], _ b: [[Int8]]) -> [[Int32]] {
        a.map { row in (0..<b[0].count).map { column in zip(row, b).reduce(Int32(0)) { $0 &+ Int32($1.0) * Int32($1.1[column]) } } }
    }

    @Test func twoByTwoComesOutAsByHand() throws {
        // (1 2; 3 4) (5 6; 7 8) = (19 22; 43 50): on an array that just holds it, on a larger one, and block by block on one cell.
        let (a, b): ([[Int8]], [[Int8]]) = ([[1, 2], [3, 4]], [[5, 6], [7, 8]])
        for size in [2, 5, 1] {
            let run = try SystolicArray(size: size).multiply(a, b)
            #expect(run.product == [[19, 22], [43, 50]] && run.multiplies == 8, "\(size)")
        }
        // Where the array holds the product, the last two numbers meet in the far corner after 2 + 2 + 2 − 2 cycles. One cell
        // makes the product's four numbers one after another, two cycles each.
        #expect(try SystolicArray(size: 2).multiply(a, b).cycles == 4)
        #expect(try SystolicArray(size: 5).multiply(a, b).cycles == 4)
        #expect(try SystolicArray(size: 1).multiply(a, b).cycles == 8)
        #expect(try SystolicArray(size: 2).multiply(a, b).bytes == 24)
        #expect(try SystolicArray(size: 1).multiply(a, b).bytes == 32)
    }

    @Test func anyShapeComesOutAsTheStraightSum() throws {
        var dice = Dice(seed: 11)
        for (rows, inner, columns) in [(1, 1, 1), (3, 5, 2), (8, 8, 8), (9, 4, 17), (20, 33, 7), (5, 1, 6)] {
            let a = dice.matrix(rows, inner), b = dice.matrix(inner, columns)
            for size in [1, 4, 8] {
                let run = try SystolicArray(size: size).multiply(a, b)
                #expect(run.product == straight(a, b), "\(rows) x \(inner) x \(columns) on \(size)")
            }
        }
        // The largest and the smallest numbers of 8 bits, squared and summed.
        let extremes = try SystolicArray(size: 2).multiply([[-128, 127], [127, -128]], [[-128, 127], [127, -128]])
        #expect(extremes.product == [[32513, -32512], [-32512, 32513]])
    }

    @Test func aBlockTakesItsStreamAndItsTwoSides() throws {
        var dice = Dice(seed: 5)
        // A block of m rows and p columns of sums over k numbers: the last two meet in the far corner after k + m + p − 2 cycles.
        // It reads its m rows and p columns of k bytes, and writes m · p sums of four.
        for (rows, inner, columns, cycles) in [(8, 8, 8, 22), (1, 40, 1, 40), (8, 100, 3, 109), (2, 1, 5, 6)] {
            let run = try SystolicArray(size: 8).multiply(dice.matrix(rows, inner), dice.matrix(inner, columns))
            #expect(run.cycles == cycles && run.multiplies == rows * inner * columns, "\(rows) \(inner) \(columns): \(run.cycles)")
            #expect(run.bytes == (rows + columns) * inner + 4 * rows * columns, "\(rows) \(inner) \(columns): \(run.bytes)")
        }
        // 20 rows by 7 columns over 33 numbers are three blocks, of 8, 8 and 4 rows: 46 + 46 + 42 cycles. Each block reads its
        // rows and the whole second matrix: 2 · (15 · 33 + 224) + (11 · 33 + 112) bytes.
        let run = try SystolicArray(size: 8).multiply(dice.matrix(20, 33), dice.matrix(33, 7))
        #expect(run.cycles == 134 && run.multiplies == 4620 && run.bytes == 1913, "\(run.cycles) \(run.bytes)")
        #expect(abs(run.rate - 4620.0 / 134) < 1e-12 && abs(run.intensity - 4620.0 / 1913) < 1e-12)
    }

    @Test func sumsWrapAsARegisterDoes() throws {
        // −128 squared is 2¹⁴, and 2¹⁷ of them make 2³¹, one more than a sum of 32 bits holds: it comes round to the lowest number.
        let row = [[Int8](repeating: -128, count: 1 << 17)], column = [[Int8]](repeating: [-128], count: 1 << 17)
        let run = try SystolicArray(size: 1).multiply(row, column)
        #expect(run.product == [[Int32.min]] && run.cycles == 1 << 17)
    }

    @Test func whatIsNoMatrixIsRefused() throws {
        let array = try SystolicArray(size: 4)
        for none in [[], [[]], [[1, 2], [3]]] as [[[Int8]]] {
            #expect(throws: SystolicArray.Problem("the first matrix is no rectangle of numbers")) { try array.multiply(none, [[1]]) }
        }
        for none in [[], [[], []], [[1, 2], [3]]] as [[[Int8]]] {
            #expect(throws: SystolicArray.Problem("the second matrix is no rectangle of numbers")) { try array.multiply([[1, 2]], none) }
        }
        #expect(throws: SystolicArray.Problem("rows of 2 numbers cannot be multiplied by a matrix of 3 rows")) { try array.multiply([[1, 2]], [[1], [2], [3]]) }
        #expect(throws: SystolicArray.Problem("an array has a cell or more along its side, not 0")) { try SystolicArray(size: 0) }
        #expect(throws: SystolicArray.Problem("a memory moves a byte or more a cycle, not 0")) { try SystolicArray(size: 4, bandwidth: 0) }
        #expect(try SystolicArray(size: 1, bandwidth: 1).multiply([[3]], [[-4]]).product == [[-12]])
    }

    @Test func aSlowMemoryMakesTheArrayWait() throws {
        var dice = Dice(seed: 3)
        let a = dice.matrix(4, 16), b = dice.matrix(16, 4)
        // Four rows and four columns over 16 numbers: 22 steps, 128 bytes in and 64 out. A memory of 8 bytes a cycle keeps up with
        // the 8 numbers a step takes in, and takes the sums back in 8 cycles; one of 1000 takes them in one.
        #expect(try SystolicArray(size: 4, bandwidth: 8).multiply(a, b).cycles == 22 + 8)
        #expect(try SystolicArray(size: 4, bandwidth: 1000).multiply(a, b).cycles == 22 + 1)
        // At 2 bytes a cycle the last numbers are in after 64 cycles, three more steps bring them to the far corner, and the sums
        // take 32 cycles. The product is the same.
        let slow = try SystolicArray(size: 4, bandwidth: 2).multiply(a, b)
        #expect(slow.cycles == 64 + 3 + 32 && slow.product == straight(a, b) && slow.bytes == 192)
        // At 3 the 128 bytes take 43 cycles, not 42 and two thirds, and the 64 out take 22.
        #expect(try SystolicArray(size: 4, bandwidth: 3).multiply(a, b).cycles == 43 + 3 + 22)
        // At 5 the last step but one waits for its 126th byte, which comes in the 26th cycle, not after 25.2; the last step, its
        // two bytes there already, is done in the 27th. The sums take 13 cycles.
        #expect(try SystolicArray(size: 4, bandwidth: 5).multiply(a, b).cycles == 27 + 3 + 13)
        // The array alone counts its steps, and no cycles for its sums.
        #expect(try SystolicArray(size: 4).multiply(a, b).cycles == 22)
    }

    @Test func aLongProductRunsAtItsRoofline() throws {
        var dice = Dice(seed: 8)
        let a = dice.matrix(8, 512), b = dice.matrix(512, 8)
        // 8 rows and 8 columns over 512 numbers fill an array of 8 by 8: 32768 products for 8192 bytes in and 256 out. Whatever
        // its memory's bandwidth, the array does no more products a cycle than its roofline allows, and no less than nine tenths.
        var rates: [Double] = []
        for bandwidth in [1, 2, 4, 8, 12, 16, 17, 24, 64, 1024] {
            let array = try SystolicArray(size: 8, bandwidth: bandwidth), run = try array.multiply(a, b)
            let roof = array.roofline.rate(intensity: run.intensity)
            #expect(run.rate <= roof && run.rate >= 0.9 * roof, "\(bandwidth): \(run.rate) of \(roof)")
            rates.append(run.rate)
        }
        // Below 16 bytes a cycle the memory sets the pace, and twice the bandwidth is twice the rate; above, the cells set it.
        #expect((0..<3).allSatisfy { abs(rates[$0 + 1] / rates[$0] - 2) < 0.02 }, "\(rates)")
        #expect(rates[9] / rates[8] < 1.03 && rates[8] > 60 && rates[9] < 64, "\(rates)")
        // The array alone has its cells for a roofline: 64 products a cycle, and the long product runs at 62 of them.
        let alone = try SystolicArray(size: 8), unfed = try alone.multiply(a, b)
        #expect(alone.roofline == Roofline(peak: 64, bandwidth: .infinity) && abs(unfed.rate - 32768.0 / 526) < 1e-12)
        // A short product is far below its roofline, which is a ceiling and no estimate: the cells stand idle while the numbers
        // make their way across.
        let short = try SystolicArray(size: 8, bandwidth: 1024).multiply(dice.matrix(8, 4), dice.matrix(4, 8))
        #expect(short.rate < 0.25 * 64 && short.cycles == 19, "\(short.rate)")
    }
}
