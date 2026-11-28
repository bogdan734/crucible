import Foundation

/// A small neural network of full layers: each of a layer's outputs is its inputs times their weights, summed, and a bias. Between
/// layers, what is below nought is cut to nought; the last layer's sums are the answer.
public struct TinyNet: Sendable, Equatable {
    public struct Layer: Sendable, Equatable {
        /// A row for each output, in it a weight for each input.
        public var weights: [[Double]]
        public var bias: [Double]

        public init(weights: [[Double]], bias: [Double]) { (self.weights, self.bias) = (weights, bias) }
    }

    /// The network in whole numbers, as an accelerator runs it (after Jacob and others, 2018, with nought standing for nought): a
    /// number is so many steps, in 8 bits; a layer's sums, of 32 bits, are in steps that are its inputs' step times its weights'.
    public struct Quantized: Sendable, Equatable {
        /// A multiplication by a fraction done in whole numbers: by `multiplier`, of which 31 + `shift` bits are then dropped with
        /// rounding. What comes out above 127 is held there.
        public struct Rescale: Sendable, Equatable {
            public var multiplier: Int32
            public var shift: Int

            init(_ factor: Double) {
                // The factor as a fraction from a half up to one, times a power of two; the fraction in steps of 2⁻³¹.
                var scaled = (factor.significand / 2 * 2_147_483_648).rounded(), power = Int(factor.exponent) + 1
                if scaled == 2_147_483_648 { (scaled, power) = (scaled / 2, power + 1) }
                (multiplier, shift) = (Int32(scaled), -power)
            }

            /// `sum`, which is not below nought, times the factor.
            func apply(_ sum: Int32) -> Int8 {
                Int8(min((Int64(sum) * Int64(multiplier) + (1 << (30 + shift))) >> (31 + shift), 127))
            }
        }

        public struct Layer: Sendable, Equatable {
            /// A row for each input, in it a weight for each output: the second matrix of the array's product.
            public var weights: [[Int8]]
            public var bias: [Int32]
            /// What brings the layer's sums to the next layer's steps; nil for the last layer, whose sums are the answer.
            public var rescale: Rescale?
        }

        /// What a step of the inputs is worth, and a step of the last layer's sums.
        public var inputStep: Double
        public var outputStep: Double
        public var layers: [Layer]

        /// The answers for a batch of `inputs`, each layer's products made on `array`, and the cycles the array took. Adding the
        /// biases, cutting at nought and bringing the sums to the next layer's steps are done beside the array and take none.
        public func forward(_ inputs: [[Double]], on array: SystolicArray) throws(SystolicArray.Problem) -> (outputs: [[Double]], cycles: Int) {
            var numbers = inputs.map { $0.map { Int8(max(min(($0 / inputStep).rounded(), 127), -127)) } }
            var sums: [[Int32]] = [], cycles = 0
            for layer in layers {
                let run = try array.multiply(numbers, layer.weights)
                cycles += run.cycles
                sums = run.product.map { zip($0, layer.bias).map { $0 &+ $1 } }
                if let rescale = layer.rescale { numbers = sums.map { $0.map { rescale.apply(max($0, 0)) } } }
            }
            return (sums.map { $0.map { Double($0) * outputStep } }, cycles)
        }
    }

    public var layers: [Layer]

    public init(layers: [Layer]) { self.layers = layers }

    public func forward(_ input: [Double]) -> [Double] { outputs(input).last ?? input }

    /// The network in whole numbers. The inputs' step is taken from the largest of `inputs`, a layer's weights' step from its
    /// largest weight, and its outputs' step from the largest output it gives for `inputs`: each largest is 127 steps.
    public func quantized(over inputs: [[Double]]) -> Quantized {
        /// The step that makes `largest` 127 steps; with no largest, or nought for it, a step of one.
        func step(_ largest: Double?) -> Double {
            if let largest, largest > 0 { largest / 127 } else { 1 }
        }
        let seen = inputs.map { outputs($0) }
        var made = Quantized(inputStep: step(inputs.joined().map { abs($0) }.max()), outputStep: 0, layers: [])
        made.outputStep = made.inputStep
        for (index, layer) in layers.enumerated() {
            let weightStep = step(layer.weights.joined().map { abs($0) }.max()), sumStep = made.outputStep * weightStep
            let last = index == layers.count - 1
            made.outputStep = last ? sumStep : step(seen.compactMap { $0[index].max() }.max())
            made.layers.append(
                Quantized.Layer(
                    weights: (layer.weights.first ?? []).indices.map { input in layer.weights.map { Int8(($0[input] / weightStep).rounded()) } },
                    bias: layer.bias.map { Int32(max(min(($0 / sumStep).rounded(), 2_147_483_647), -2_147_483_648)) },
                    rescale: last ? nil : Quantized.Rescale(sumStep / made.outputStep)))
        }
        return made
    }

    /// Each layer's outputs for `input`.
    private func outputs(_ input: [Double]) -> [[Double]] {
        var all: [[Double]] = []
        for (index, layer) in layers.enumerated() {
            let sums = zip(layer.weights, layer.bias).map { row, bias in zip(row, all.last ?? input).reduce(bias) { $0 + $1.0 * $1.1 } }
            all.append(index < layers.count - 1 ? sums.map { max($0, 0) } : sums)
        }
        return all
    }
}
