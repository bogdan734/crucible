import Testing

@testable import CrucibleStudy

/// Points spread over a box so that each input's range is cut into as many strata as there are points and every stratum holds one.
@Suite struct LatinHypercubeTests {
    @Test func everyStratumOfEveryInputHoldsOnePoint() {
        // 10 points in a box of three inputs, one of them with a negative range: the stratum of a point in each input is its place in
        // the range's tenths, and the ten strata are all there.
        let bounds = [0.0...1.0, -5.0...(-1.0), 100.0...300.0]
        let points = LatinHypercube.points(count: 10, bounds: bounds, seed: 7)
        #expect(points.count == 10 && points.allSatisfy { $0.count == 3 })
        for (column, range) in bounds.enumerated() {
            let strata = points.map { Int(($0[column] - range.lowerBound) / (range.upperBound - range.lowerBound) * 10) }
            #expect(strata.sorted() == Array(0..<10), "input \(column): \(strata)")
        }
    }

    @Test func aSeedGivesTheSamePointsAndAnotherSeedOthers() {
        let bounds = [0.0...1.0, 0.0...1.0]
        let (first, again, other) = (
            LatinHypercube.points(count: 20, bounds: bounds, seed: 1), LatinHypercube.points(count: 20, bounds: bounds, seed: 1),
            LatinHypercube.points(count: 20, bounds: bounds, seed: 2)
        )
        #expect(first == again && first != other)
    }

    @Test func pointsStayWithinTheirBoundsAndAnInputOfNoWidthIsHeld() {
        let points = LatinHypercube.points(count: 50, bounds: [2.0...2.0, -3.0...3.0], seed: 3)
        #expect(points.allSatisfy { $0[0] == 2 && (-3.0...3.0).contains($0[1]) })
        #expect(LatinHypercube.points(count: 0, bounds: [0.0...1.0], seed: 3).isEmpty)
    }

    @Test func eachInputIsShuffledOnItsOwn() {
        // Twenty points in two inputs: the strata of the first, in the order of the points, are not the second's, nor are they in order.
        let points = LatinHypercube.points(count: 20, bounds: [0.0...1.0, 0.0...1.0], seed: 9)
        let (first, second) = (points.map { Int($0[0] * 20) }, points.map { Int($0[1] * 20) })
        #expect(first != second && first != Array(0..<20) && second != Array(0..<20), "\(first) and \(second)")
    }

    @Test func pointsAreSpreadWithinTheirStrataNotPutAtTheirMiddles() {
        // A hundred points in one input: the offsets within the tenths of a hundredth, 0.01 wide, are not all one number.
        let points = LatinHypercube.points(count: 100, bounds: [0.0...1.0], seed: 5).map { $0[0] }
        let offsets = Set(points.map { ($0 * 100).truncatingRemainder(dividingBy: 1) })
        #expect(offsets.count > 90 && points.allSatisfy { (0.0...1.0).contains($0) })
    }
}
