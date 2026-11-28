import Foundation
import Testing

@testable import CrucibleCircuit

/// The small network: in floats, and in whole numbers of 8 bits on the array of multiplying cells.
@Suite struct TinyNetTests {
    private let small = TinyNet(layers: [.init(weights: [[1, -1], [0.5, 0.5]], bias: [0, -1]), .init(weights: [[2, -4]], bias: [0.25])])

    /// Points of the square from −1 to 1, and whether each lies in the disc of radius √0.45 about its middle.
    private func ring(_ count: Int, _ dice: inout Dice) -> (points: [[Double]], inside: [Bool]) {
        let points = (0..<count).map { _ in [2 * dice.next() - 1, 2 * dice.next() - 1] }
        return (points, points.map { $0[0] * $0[0] + $0[1] * $0[1] < 0.45 })
    }

    /// A network of two inputs, `hidden` cells and two answers, taught to tell the points inside from those outside: plain descent
    /// down the slope of the cross-entropy of its softmax, over the whole set at each step, from weights the dice give.
    private func taught(_ points: [[Double]], _ inside: [Bool], hidden: Int, steps: Int, rate: Double, _ dice: inout Dice) -> TinyNet {
        var first = (0..<hidden).map { _ in [2 * dice.next() - 1, 2 * dice.next() - 1] }, firstBias = [Double](repeating: 0, count: hidden)
        var second = (0..<2).map { _ in (0..<hidden).map { _ in dice.next() - 0.5 } }, secondBias = [0.0, 0.0]
        for _ in 0..<steps {
            var slope = first.map { _ in [0.0, 0.0] }, slopeBias = [Double](repeating: 0, count: hidden)
            var slopeSecond = second.map { $0.map { _ in 0.0 } }, slopeSecondBias = [0.0, 0.0]
            for (x, isInside) in zip(points, inside) {
                let sums = (0..<hidden).map { first[$0][0] * x[0] + first[$0][1] * x[1] + firstBias[$0] }
                let cut = sums.map { max($0, 0) }
                let answers = (0..<2).map { answer in zip(second[answer], cut).reduce(secondBias[answer]) { $0 + $1.0 * $1.1 } }
                let top = max(answers[0], answers[1]), weights = answers.map { exp($0 - top) }, whole = weights[0] + weights[1]
                let wrong = [weights[0] / whole - (isInside ? 0 : 1), weights[1] / whole - (isInside ? 1 : 0)]
                for answer in 0..<2 {
                    slopeSecondBias[answer] += wrong[answer]
                    for cell in 0..<hidden { slopeSecond[answer][cell] += wrong[answer] * cut[cell] }
                }
                for cell in 0..<hidden where sums[cell] > 0 {
                    let back = wrong[0] * second[0][cell] + wrong[1] * second[1][cell]
                    slopeBias[cell] += back
                    slope[cell][0] += back * x[0]
                    slope[cell][1] += back * x[1]
                }
            }
            let stride = rate / Double(points.count)
            for cell in 0..<hidden {
                first[cell][0] -= stride * slope[cell][0]
                first[cell][1] -= stride * slope[cell][1]
                firstBias[cell] -= stride * slopeBias[cell]
                for answer in 0..<2 { second[answer][cell] -= stride * slopeSecond[answer][cell] }
            }
            for answer in 0..<2 { secondBias[answer] -= stride * slopeSecondBias[answer] }
        }
        return TinyNet(layers: [.init(weights: first, bias: firstBias), .init(weights: second, bias: secondBias)])
    }

    /// A layer's sums for `x`, uncut.
    private func sums(_ layer: TinyNet.Layer, _ x: [Double]) -> [Double] {
        zip(layer.weights, layer.bias).map { row, bias in zip(row, x).reduce(bias) { $0 + $1.0 * $1.1 } }
    }

    /// The most the whole-number network's answers can differ from the float one's for `x`, by what rounding to steps loses in a
    /// network of two layers. With every number within half a step of its rounded self: the first layer's sums are off by no more
    /// than Σ (|w| · half the inputs' step + half the weights' step · |rounded x|) + half the bias's step; the cells' outputs by
    /// that and half their own step; and the answers by the same sum over the second layer, with the cells' error for the inputs'.
    private func bound(_ net: TinyNet, inputStep: Double, x: [Double], cellStep: Double) -> [Double] {
        func step(_ layer: TinyNet.Layer) -> Double { (layer.weights.joined().map { abs($0) }.max() ?? 0) / 127 }
        let (first, second) = (net.layers[0], net.layers[1])
        var cells: [(value: Double, error: Double)] = []
        for (row, sum) in zip(first.weights, sums(first, x)) {
            let lost = zip(row, x).reduce(inputStep * step(first) / 2) { $0 + abs($1.0) * inputStep / 2 + step(first) / 2 * (abs($1.1) + inputStep / 2) }
            cells.append((max(sum, 0), lost + cellStep * (0.5 + 1e-6)))
        }
        return second.weights.map { row in
            zip(row, cells).reduce(cellStep * step(second) / 2) { $0 + abs($1.0) * $1.1.error + step(second) / 2 * ($1.1.value + $1.1.error) }
        }
    }

    @Test func aLayerSumsItsWeightedInputsAndCutsWhatIsBelowNought() {
        // (2, 1): the first layer makes 1 and 0.5, the second 2 − 2 + 0.25. (0, 3): −3 is cut to nought and 0.5 stays, −2 + 0.25:
        // the last layer's sums are not cut. A network of no layers hands its input back.
        #expect(small.forward([2, 1]) == [0.25] && small.forward([0, 3]) == [-1.75])
        #expect(TinyNet(layers: []).forward([1, 2]) == [1, 2])
    }

    @Test func wholeNumbersGoThroughTheWholeNumberNetworkExactly() throws {
        // Inputs up to 127, a step of one. A first layer that hands them on: its weight of one is 127 steps, its sums are 127
        // times the cells' outputs, and the multiplication by 1/127 is done as by 1082196484 with 37 bits dropped. A second layer
        // whose largest weight is 127, a step of one again. Nothing is rounded away: the answers are the float network's.
        let net = TinyNet(layers: [.init(weights: [[1, 0], [0, 1]], bias: [0, 0]), .init(weights: [[127, -127], [-64, 3]], bias: [5, -9])])
        let inputs: [[Double]] = [[127, -127], [3, 100], [-50, 0], [64, 64], [0, 0], [-127, 127]]
        let quantized = net.quantized(over: inputs)
        #expect(quantized.inputStep == 1 && quantized.outputStep == 1 && quantized.layers.count == 2)
        #expect(quantized.layers[0].weights == [[127, 0], [0, 127]] && quantized.layers[0].bias == [0, 0])
        #expect(quantized.layers[0].rescale?.multiplier == 1_082_196_484 && quantized.layers[0].rescale?.shift == 6)
        #expect(quantized.layers[1].weights == [[127, -64], [-127, 3]] && quantized.layers[1].bias == [5, -9] && quantized.layers[1].rescale == nil)
        let found = try quantized.forward(inputs, on: try SystolicArray(size: 4))
        #expect(found.outputs == inputs.map { net.forward($0) }, "\(found.outputs)")
        #expect(found.outputs[0] == [16134, -8137])
        // Six rows of two numbers by two columns, twice: blocks of four rows and of two, 2 + 4 + 2 − 2 and 2 + 2 + 2 − 2 cycles.
        #expect(found.cycles == 2 * (6 + 4))
    }

    @Test func aMultiplicationByAFractionIsDoneInWholeNumbers() {
        // A half is 2³⁰ of 2³¹: 3 comes to 1.5 and is rounded up to 2, 1 to a half and up to 1, 4 to 2.
        let half = TinyNet.Quantized.Rescale(0.5)
        #expect(half.multiplier == 1 << 30 && half.shift == 0 && [3, 1, 4, 0].map { half.apply($0) } == [2, 1, 2, 0])
        // A factor a hair below one rounds up to 2³¹, which 32 bits with a sign do not hold: it is 2³⁰ with a bit less dropped.
        let nearlyOne = TinyNet.Quantized.Rescale(1 - 0x1p-40)
        #expect(nearlyOne.multiplier == 1 << 30 && nearlyOne.shift == -1 && nearlyOne.apply(100) == 100)
        // Three is three quarters of four. What comes out above 127 is held there.
        let three = TinyNet.Quantized.Rescale(3)
        #expect(three.multiplier == 3 << 29 && three.shift == -2 && three.apply(5) == 15 && three.apply(42) == 126 && three.apply(43) == 127)
        // A small factor: 1/1000 of 2 147 483 647 is 2 147 483.6 before the hold, and of 126 499 it is 126 and of 126 500, 127.
        let small = TinyNet.Quantized.Rescale(0.001)
        #expect(small.apply(126_499) == 126 && small.apply(126_500) == 127 && small.apply(499) == 0 && small.apply(500) == 1 && small.apply(.max) == 127)
    }

    @Test func numbersGoToTheirNearestStep() throws {
        // Steps of one all through: the largest input and the largest weight are 127. A weight of 2.7 is 3 steps and one of −2.7
        // is −3; a bias of 0.6 is one step, and so is an input of 0.6; 1.4 is one step and −1.6 is −2.
        let net = TinyNet(layers: [.init(weights: [[127, 2.7, -2.7]], bias: [0.6])])
        let quantized = net.quantized(over: [[127, 0, 0]])
        #expect(quantized.layers[0].weights == [[127], [3], [-3]] && quantized.layers[0].bias == [1])
        #expect(quantized.inputStep == 1 && quantized.outputStep == 1)
        let found = try quantized.forward([[0.6, 0, 0], [0, 1.4, 0], [0, 0, -1.6]], on: try SystolicArray(size: 2))
        #expect(found.outputs == [[128], [4], [7]], "\(found.outputs)")
    }

    @Test func aLayerOfNoughtsAndABiasBeyondItsRegisterAreNoTrouble() throws {
        // Weights that are all nought have no largest to take a step from: the step is one, and the answer is the bias, to half
        // a step of the layer's sums, which is the inputs' 2/127: 3.1 is 196.85 steps, rounded to 197.
        let flat = TinyNet(layers: [.init(weights: [[0, 0]], bias: [3.1])]).quantized(over: [[1, -2]])
        #expect(flat.inputStep == 2.0 / 127 && flat.outputStep == 2.0 / 127 && flat.layers[0].weights == [[0], [0]] && flat.layers[0].bias == [197])
        let answer = try flat.forward([[1, -2], [0.5, 0.5]], on: try SystolicArray(size: 2)).outputs
        #expect(answer.count == 2 && answer.allSatisfy { abs($0[0] - 3.1) <= 1.0 / 127 }, "\(answer)")
        // Inputs that are all nought: a step of one as well.
        #expect(small.quantized(over: [[0, 0]]).inputStep == 1)
        // A bias beyond what 32 bits hold at the layer's step is held at the register's end.
        let huge = TinyNet(layers: [.init(weights: [[1], [1]], bias: [1e12, -1e12])]).quantized(over: [[1]])
        #expect(huge.layers[0].bias == [.max, .min])
        // An input beyond the largest the steps were set by is held at 127 steps, either way: where 1 was the largest, −5 and 5
        // go through a weight of one as −1 and 1.
        let one = TinyNet(layers: [.init(weights: [[1]], bias: [0])]).quantized(over: [[1]])
        let held = try one.forward([[-5], [5], [-1]], on: try SystolicArray(size: 2)).outputs
        #expect(held.map { ($0[0] * 1e9).rounded() / 1e9 } == [-1, 1, -1], "\(held)")
        // The largest weight sets the step by its size, whatever its sign: of 2 and −4, the −4 is −127 steps.
        #expect(small.quantized(over: [[2, 1]]).layers[1].weights[1] == [-127])
    }

    @Test func aTaughtNetworkAnswersInWholeNumbersWithinWhatRoundingLoses() throws {
        var dice = Dice(seed: 1)
        let (points, inside) = ring(160, &dice)
        let net = taught(points, inside, hidden: 12, steps: 300, rate: 1, &dice)
        func picksInside(_ answers: [Double]) -> Bool { answers[1] > answers[0] }
        // In floats the network has learnt its ring: right on all but a few of the points it was taught on, and on 19 of 20 fresh.
        let right = zip(points, inside).filter { picksInside(net.forward($0.0)) == $0.1 }.count
        var fresh = Dice(seed: 2)
        let (others, othersInside) = ring(400, &fresh)
        let rightFresh = zip(others, othersInside).filter { picksInside(net.forward($0.0)) == $0.1 }.count
        #expect(right >= 157 && rightFresh >= 376, "\(right) of 160, \(rightFresh) of 400")

        // In whole numbers, on an array of 8 by 8 cells: 20 blocks of 8 points, each through 2 numbers to 8 cells and to 4 more,
        // then through 12 numbers to 2 answers.
        let quantized = net.quantized(over: points), array = try SystolicArray(size: 8)
        let found = try quantized.forward(points, on: array)
        #expect(found.cycles == 20 * ((2 + 8 + 8 - 2) + (2 + 8 + 4 - 2)) + 20 * (12 + 8 + 2 - 2))
        // The steps: the inputs' from the largest input, the answers' from the cells' largest output and the second layer's
        // largest weight.
        let inputStep = (points.joined().map { abs($0) }.max() ?? 0) / 127
        let cellStep = (points.map { sums(net.layers[0], $0).max() ?? 0 }.max() ?? 0) / 127
        let lastStep = (net.layers[1].weights.joined().map { abs($0) }.max() ?? 0) / 127
        #expect(quantized.inputStep == inputStep && abs(quantized.outputStep / (cellStep * lastStep) - 1) < 1e-12)
        // No answer is further from the float network's than rounding can put it: at the worst a tenth of the largest answer, and
        // in this run not a fiftieth.
        var worst = 0.0, widest = 0.0, furthest = 0.0, largest = 0.0, sure = 0, agreed = 0
        for (index, x) in points.enumerated() {
            let exact = net.forward(x), limit = bound(net, inputStep: inputStep, x: x, cellStep: cellStep)
            for answer in 0..<2 {
                worst = max(worst, abs(found.outputs[index][answer] - exact[answer]) / limit[answer])
                furthest = max(furthest, abs(found.outputs[index][answer] - exact[answer]))
                widest = max(widest, limit[answer])
                largest = max(largest, abs(exact[answer]))
            }
            // Where the float answers differ by more than rounding can shift them, the choice is the same, as it must be.
            if abs(exact[0] - exact[1]) > limit[0] + limit[1] {
                sure += 1
                #expect(picksInside(found.outputs[index]) == picksInside(exact), "\(x)")
            }
            agreed += picksInside(found.outputs[index]) == picksInside(exact) ? 1 : 0
        }
        #expect(worst <= 1 && worst > 0.01, "\(worst)")
        #expect(widest < 0.15 * largest && furthest < 0.03 * largest, "\(furthest) and \(widest) of \(largest)")
        #expect(sure >= 140 && agreed >= 158, "\(sure) sure, \(agreed) agreed")
        // On fresh points, a few of them beyond the largest it was set by, the whole-number network chooses as the float one does.
        let freshFound = try quantized.forward(others, on: array).outputs
        let same = zip(freshFound, others).filter { picksInside($0.0) == picksInside(net.forward($0.1)) }.count
        let rightWhole = zip(freshFound, othersInside).filter { picksInside($0.0) == $0.1 }.count
        #expect(same >= 392 && rightWhole >= 372, "\(same) the same, \(rightWhole) right of 400")
    }
}
