import Foundation

/// A chip's heat as an electric circuit, solved by the same equations: kelvins for volts, watts for amperes, a way out for heat,
/// in kelvins a watt, for a resistance, and a heat capacity, in joules a kelvin, for a capacitor. Each block of the chip puts its
/// watts in at its own place and passes them by its own way out to the first of the stages — the die, the case, the heat sink —
/// which pass them on, one to the next and the last to the air.
public struct ChipHeat: Sendable, Equatable {
    public struct Block: Sendable, Equatable {
        public var name: String
        /// Watts it turns to heat; kelvins a watt from it to the first stage; joules a kelvin it holds.
        public var watts: Double
        public var resistance: Double
        public var capacity: Double

        public init(name: String, watts: Double, resistance: Double, capacity: Double) {
            (self.name, self.watts, self.resistance, self.capacity) = (name, watts, resistance, capacity)
        }
    }

    public struct Stage: Sendable, Equatable {
        public var name: String
        /// Kelvins a watt from it to the next stage, or from the last to the air; joules a kelvin it holds.
        public var resistance: Double
        public var capacity: Double

        public init(name: String, resistance: Double, capacity: Double) { (self.name, self.resistance, self.capacity) = (name, resistance, capacity) }
    }

    public var blocks: [Block]
    public var stages: [Stage]
    /// The air's temperature, K.
    public var ambient: Double

    public init(blocks: [Block], stages: [Stage], ambient: Double) { (self.blocks, self.stages, self.ambient) = (blocks, stages, ambient) }

    /// Kelvins of every block and stage with the blocks' watts on for good.
    public func steady() throws(Circuit.Problem) -> [String: Double] {
        let volts = try circuit.operatingPoint(at: 1).voltages
        return names.reduce(into: [:]) { $0[$1] = volts[Self.node($1)] }
    }

    /// Kelvins of every block and stage from the moment the blocks are switched on, all having been as warm as the air.
    public func warming(step: Double, until end: Double) throws(Circuit.Problem) -> (times: [Double], kelvins: [String: [Double]]) {
        let trace = try circuit.transient(step: step, until: end)
        return (trace.times, names.reduce(into: [:]) { $0[$1] = trace.voltages[Self.node($1)] })
    }

    private var names: [String] { blocks.map(\.name) + stages.map(\.name) }

    /// The circuit that stands for the chip: the air a source of its kelvins, each block's watts a current switched on at time
    /// nought, each way out a resistor, and each capacity a capacitor to the nought of the scale.
    private var circuit: Circuit {
        var circuit = Circuit()
        circuit.voltage("the air", plus: "air", minus: Circuit.ground, .constant(ambient))
        let places = stages.map { Self.node($0.name) } + ["air"]
        for block in blocks {
            circuit.current("\(block.name)'s watts", from: Circuit.ground, to: Self.node(block.name), .step(block.watts))
            circuit.resistor("\(block.name)'s way out", Self.node(block.name), places[0], ohms: block.resistance)
            circuit.capacitor("\(block.name)'s heat capacity", Self.node(block.name), Circuit.ground, farads: block.capacity)
        }
        for (index, stage) in stages.enumerated() {
            circuit.resistor("\(stage.name)'s way out", places[index], places[index + 1], ohms: stage.resistance)
            circuit.capacitor("\(stage.name)'s heat capacity", places[index], Circuit.ground, farads: stage.capacity)
        }
        return circuit
    }

    /// A part's place in the circuit, named so that no part's name is the air's or the ground's.
    private static func node(_ name: String) -> String { "at " + name }
}
