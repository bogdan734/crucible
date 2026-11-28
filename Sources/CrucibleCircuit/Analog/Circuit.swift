import Foundation

/// An electric circuit: parts joined at named nodes, of which "0" is the ground. It is solved by the modified nodal method (Ho,
/// Ruehli and Brennan, 1975): the unknowns are the nodes' voltages and the currents through the voltage sources and the coils,
/// with an equation for each — the currents leaving a node sum to nought; a source holds its voltage. Where a diode or a
/// transistor bends the equations, they are solved by Newton's steps; through time, capacitors and coils are stepped by the
/// trapezoid rule, the first step by Euler's backward one.
public struct Circuit: Sendable, Equatable {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// What a source gives as time goes: the same always; nothing up to time nought and a steady value after it, as when a switch
    /// is closed; or a sine about nought that starts at nought.
    public enum Wave: Sendable, Equatable {
        case constant(Double)
        case step(Double)
        case sine(amplitude: Double, hertz: Double)

        func value(at time: Double) -> Double {
            switch self {
            case .constant(let value): value
            case .step(let value): time > 0 ? value : 0
            case .sine(let amplitude, let hertz): amplitude * sin(2 * .pi * hertz * time)
            }
        }
    }

    /// A junction by Shockley's equation: the current is the saturation current times (e to the voltage over the emission factor
    /// times the thermal voltage, less one). The thermal voltage kT/q is that of 300 K. Beside the junction lies a leak of a
    /// million-millionth of a siemens, as circuit simulators have, which keeps a node held only by shut junctions solvable.
    public struct Diode: Sendable, Equatable {
        public var saturation = 1e-14
        public var emission = 1.0
        public var thermal = 0.025852

        public init() {}

        /// The voltage that multiplies the current by e.
        var unit: Double { emission * thermal }

        /// Amperes through the junction with `volts` across it, and the slope of that in siemens.
        func current(at volts: Double) -> (amperes: Double, slope: Double) {
            let grown = saturation * exp(volts / unit)
            return (grown - saturation, grown / unit)
        }
    }

    /// A field-effect transistor by the square law (Shichman and Hodges, 1968). With the gate less than the threshold above the
    /// source no current flows; with the drain lower than the gate less the threshold, the current is the gain times (that
    /// overdrive times the drain's voltage, less half its square); above, half the gain times the overdrive squared. Both are
    /// multiplied by one and the drain's voltage times the modulation. A p-channel transistor is the same with every voltage
    /// turned over, its threshold a negative number. The channel works either way round, and has the same leak beside it as a diode.
    public struct Mosfet: Sendable, Equatable {
        public enum Channel: Sendable, Equatable { case n, p }

        public var channel: Channel
        /// Volts; amperes a volt squared, the process's gain times width over length; and 1/volt.
        public var threshold: Double
        public var gain: Double
        public var modulation: Double

        public init(_ channel: Channel, threshold: Double, gain: Double, modulation: Double = 0) {
            (self.channel, self.threshold, self.gain, self.modulation) = (channel, threshold, gain, modulation)
        }

        /// Amperes from drain to source, and their slopes by the gate's voltage and by the drain's, for the gate and the drain so
        /// many volts above the source: an n-channel transistor's, the drain no lower than the source.
        func current(gate: Double, drain: Double, threshold: Double) -> (amperes: Double, byGate: Double, byDrain: Double) {
            let over = gate - threshold, long = 1 + modulation * drain
            guard over > 0 else { return (0, 0, 0) }
            if drain < over {
                let core = over * drain - drain * drain / 2
                return (gain * core * long, gain * drain * long, gain * (over - drain) * long + gain * core * modulation)
            }
            return (gain / 2 * over * over * long, gain * over * long, gain / 2 * over * over * modulation)
        }
    }

    /// The circuit at one moment: volts at each node, the ground's nought among them, and amperes through each part from its first
    /// node to its second — through a transistor, from its drain to its source.
    public struct State: Sendable, Equatable {
        public var time: Double
        public var voltages: [String: Double]
        public var currents: [String: Double]
    }

    /// The circuit through time: the moments, and at each of them every node's volts and every part's amperes.
    public struct Trace: Sendable, Equatable {
        public var times: [Double] = []
        public var voltages: [String: [Double]] = [:]
        public var currents: [String: [Double]] = [:]
    }

    struct Part: Sendable, Equatable {
        enum Kind: Sendable, Equatable {
            case resistor(Double), capacitor(Double), inductor(Double), voltage(Wave), current(Wave), diode(Diode), mosfet(Mosfet)
        }

        var name: String
        /// Two nodes; a transistor's three are its drain, its gate and its source.
        var nodes: [String]
        var kind: Kind
    }

    public static let ground = "0"

    private(set) var parts: [Part] = []

    public init() {}

    public mutating func resistor(_ name: String, _ a: String, _ b: String, ohms: Double) { parts.append(Part(name: name, nodes: [a, b], kind: .resistor(ohms))) }

    public mutating func capacitor(_ name: String, _ a: String, _ b: String, farads: Double) { parts.append(Part(name: name, nodes: [a, b], kind: .capacitor(farads))) }

    public mutating func inductor(_ name: String, _ a: String, _ b: String, henries: Double) { parts.append(Part(name: name, nodes: [a, b], kind: .inductor(henries))) }

    /// A source that holds `plus` so many volts above `minus`.
    public mutating func voltage(_ name: String, plus: String, minus: String, _ wave: Wave) { parts.append(Part(name: name, nodes: [plus, minus], kind: .voltage(wave))) }

    /// A source that drives so many amperes through itself from `from` to `to`.
    public mutating func current(_ name: String, from: String, to: String, _ wave: Wave) { parts.append(Part(name: name, nodes: [from, to], kind: .current(wave))) }

    public mutating func diode(_ name: String, anode: String, cathode: String, _ model: Diode = Diode()) { parts.append(Part(name: name, nodes: [anode, cathode], kind: .diode(model))) }

    public mutating func mosfet(_ name: String, drain: String, gate: String, source: String, _ model: Mosfet) {
        parts.append(Part(name: name, nodes: [drain, gate, source], kind: .mosfet(model)))
    }
}
