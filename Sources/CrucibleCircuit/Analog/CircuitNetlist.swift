import Foundation

/// A circuit written as lines of words, a part to a line, as circuit simulators take it: the part's name, whose first letter says
/// what it is, then its nodes and its numbers.
///
///     R1 in out 4.7k                             a resistor between two nodes, ohms
///     C1 out 0 100n                              a capacitor, farads; L1 … a coil, henries
///     V1 in 0 5                                  a voltage source, plus then minus: 5, step 5 (on from time nought), sine 10 50
///     I1 0 out step 2m                           a current source, the node it drives from, then the node it drives to
///     D1 a k is=1e-14 n=1                        a diode, anode then cathode
///     M1 d g s nmos vt=1 k=200u lambda=0.02      a transistor: drain, gate, source; nmos or pmos
///
/// What follows `*` or `#` on a line is a note; several parts on a line are parted by semicolons. The node 0, or gnd, is the ground.
/// A number takes one of the letters f, p, n, u, m, k, meg, g, t.
public enum CircuitNetlist {
    public static func circuit(_ text: String) throws(Circuit.Problem) -> Circuit {
        var circuit = Circuit()
        // A line's note is left out first; what is left may hold several parts, parted by semicolons.
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
        for (index, part) in lines.flatMap({ line in line.element.prefix { $0 != "*" && $0 != "#" }.split(separator: ";").map { (line.offset, $0) } }) {
            let words = part.split(whereSeparator: \.isWhitespace).map { String($0) }
            guard let name = words.first else { continue }
            let none = Circuit.Problem("line \(index + 1) is no part of a circuit: \(part.trimmingCharacters(in: .whitespaces))")
            func node(_ place: Int) -> String { words[place].lowercased() == "gnd" ? Circuit.ground : words[place] }
            func number(_ word: String) throws(Circuit.Problem) -> Double {
                guard let value = value(word) else { throw none }
                return value
            }
            /// The numbers written as name=number from the word at `start` on, each of `names` once at most.
            func named(from start: Int, _ names: Set<String>) throws(Circuit.Problem) -> [String: Double] {
                var found: [String: Double] = [:]
                for word in words[start...] {
                    let halves = word.lowercased().split(separator: "=", omittingEmptySubsequences: false)
                    guard halves.count == 2, names.contains(String(halves[0])), found[String(halves[0])] == nil else { throw none }
                    found[String(halves[0])] = try number(String(halves[1]))
                }
                return found
            }
            func wave() throws(Circuit.Problem) -> Circuit.Wave {
                switch (words.count, words[3].lowercased()) {
                case (4, _): .constant(try number(words[3]))
                case (5, "dc"): .constant(try number(words[4]))
                case (5, "step"): .step(try number(words[4]))
                case (6, "sine"): .sine(amplitude: try number(words[4]), hertz: try number(words[5]))
                default: throw none
                }
            }
            switch (name.prefix(1).lowercased(), words.count) {
            case ("r", 4): circuit.resistor(name, node(1), node(2), ohms: try number(words[3]))
            case ("c", 4): circuit.capacitor(name, node(1), node(2), farads: try number(words[3]))
            case ("l", 4): circuit.inductor(name, node(1), node(2), henries: try number(words[3]))
            case ("v", 4...): circuit.voltage(name, plus: node(1), minus: node(2), try wave())
            case ("i", 4...): circuit.current(name, from: node(1), to: node(2), try wave())
            case ("d", 3...):
                let given = try named(from: 3, ["is", "n"])
                var model = Circuit.Diode()
                (model.saturation, model.emission) = (given["is"] ?? model.saturation, given["n"] ?? model.emission)
                circuit.diode(name, anode: node(1), cathode: node(2), model)
            case ("m", 5...):
                let given = try named(from: 5, ["vt", "k", "lambda"]), channels: [String: Circuit.Mosfet.Channel] = ["nmos": .n, "pmos": .p]
                guard let channel = channels[words[4].lowercased()], let threshold = given["vt"], let gain = given["k"] else { throw none }
                circuit.mosfet(name, drain: node(1), gate: node(2), source: node(3), .init(channel, threshold: threshold, gain: gain, modulation: given["lambda"] ?? 0))
            default: throw none
            }
        }
        return circuit
    }

    /// A number with its letter: 4.7k is 4700, 100n a ten-millionth, 1meg a million, 1m a thousandth. A small letter divides by
    /// its power of ten, which a float holds exactly, so that 100n is the very number written as 1e-7.
    static func value(_ word: String) -> Double? {
        let lower = word.lowercased()
        let letters: [(letter: String, times: Double, over: Double)] = [
            ("meg", 1e6, 1), ("t", 1e12, 1), ("g", 1e9, 1), ("k", 1e3, 1), ("m", 1, 1e3), ("u", 1, 1e6), ("µ", 1, 1e6), ("μ", 1, 1e6), ("n", 1, 1e9), ("p", 1, 1e12),
            ("f", 1, 1e15),
        ]
        for scale in letters where lower.hasSuffix(scale.letter) {
            if let number = Double(lower.dropLast(scale.letter.count)), number.isFinite { return number * scale.times / scale.over }
        }
        return Double(lower).flatMap { $0.isFinite ? $0 : nil }
    }
}
