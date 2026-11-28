import Foundation

/// A gas burning in a closed adiabatic reactor at constant pressure: its temperature and its mass fractions carried on by the
/// mechanism's rates, dY_k/dt = ω̇_k W_k / ρ and dT/dt = −Σ h_k ω̇_k / (ρ c_p). The rates are stiff — a radical lives
/// nanoseconds while the fuel lasts milliseconds — so each step is the second-order Rosenbrock method ROS2 of Verwer, Spee, Blom
/// and Hundsdorfer (1999), L-stable and of order two with any Jacobian, which is therefore taken by differences and kept while the
/// temperature moves less than 5 K, for twenty steps at most; the step's size keeps the difference between ROS2 and its embedded
/// first-order solution within the tolerances.
public struct ChemReactor: Sendable {
    public struct State: Sendable, Equatable {
        /// s since the start.
        public var time: Double
        public var temperature: Double
        public var massFractions: [Double]
    }

    public let kinetics: ChemKinetics
    /// Pa.
    public let pressure: Double
    public private(set) var state: State
    /// Relative tolerance, and the absolute ones of a mass fraction and of the temperature, K.
    public var relative = 1e-4, fraction = 1e-12, kelvin = 1e-6

    /// kg/kmol of each species.
    private let weights: [Double]
    private var stepSize = 1e-9
    private var jacobian: (matrix: [[Double]], temperature: Double, age: Int)?

    public init(_ kinetics: ChemKinetics, temperature: Double, pressure: Double, moleFractions: [Double]) {
        let weights = kinetics.mechanism.species.map { species in
            1000 * ChemElement.molarMass(of: Dictionary(uniqueKeysWithValues: species.composition.compactMap { key, count in ChemElement(rawValue: key).map { ($0, count) } }))
        }
        let masses = zip(moleFractions, weights).map(*), total = masses.reduce(0, +)
        (self.kinetics, self.pressure, self.weights) = (kinetics, pressure, weights)
        state = State(time: 0, temperature: temperature, massFractions: masses.map { $0 / total })
    }

    /// s from the start to the steepest rise of the temperature of `moleFractions` set going at `temperature` K and `pressure` Pa:
    /// the step at which dT/dt is greatest — the steps are short there, and a parabola through it and its neighbours moved the
    /// answer by less than a tenth of a per cent.
    public static func ignitionDelay(_ kinetics: ChemKinetics, temperature: Double, pressure: Double, moleFractions: [Double]) throws(ChemError) -> Double {
        var reactor = ChemReactor(kinetics, temperature: temperature, pressure: pressure, moleFractions: moleFractions)
        var (steepest, slope) = (0.0, try reactor.change(reactor.vector)[0])
        while true {
            try reactor.step()
            let now = try reactor.change(reactor.vector)[0]
            if now > slope { (steepest, slope) = (reactor.state.time, now) }
            if reactor.state.temperature > temperature + 400, now < 0.2 * slope { return steepest }
        }
    }

    /// J/kg of the mixture.
    public func enthalpy() throws(ChemError) -> Double {
        var total = 0.0
        for (species, (fraction, weight)) in zip(kinetics.mechanism.species, zip(state.massFractions, weights)) {
            total += fraction / weight * 1000 * (try species.thermo.enthalpy(state.temperature))
        }
        return total
    }

    /// One step of ROS2, as long as its error allows, the next one's size chosen from it.
    public mutating func step() throws(ChemError) {
        let y = vector, now = try change(y), gamma = 1 + 1 / 2.squareRoot()
        if jacobian.map({ abs($0.temperature - y[0]) > 5 || $0.age >= 20 }) ?? true { jacobian = (try differences(y, now), y[0], 0) }
        let matrix = jacobian?.matrix ?? []
        while true {
            let h = stepSize
            let system = matrix.enumerated().map { i, row in row.enumerated().map { j, value -> Double in (i == j ? 1.0 : 0.0) - gamma * h * value } }
            let (factors, order) = Self.decompose(system)
            let first = Self.solve(factors, order, now)
            let ahead = try change(zip(y, first).map { $0 + h * $1 })
            let second = Self.solve(factors, order, zip(ahead, first).map { $0 - 2 * $1 })
            let next = (0..<y.count).map { i -> Double in y[i] + 1.5 * h * first[i] + 0.5 * h * second[i] }
            var error = 0.0
            for i in y.indices {
                let allowed = (i == 0 ? kelvin : fraction) + relative * abs(next[i])
                error = max(error, abs(0.5 * h * (first[i] + second[i])) / allowed)
            }
            stepSize = h * min(5, max(0.2, 0.9 / max(error, 1e-10).squareRoot()))
            if error <= 1 {
                state = State(time: state.time + h, temperature: next[0], massFractions: Array(next.dropFirst()))
                jacobian?.age += 1
                return
            }
        }
    }

    /// The temperature, then the mass fractions.
    private var vector: [Double] { [state.temperature] + state.massFractions }

    /// dT/dt and dY_k/dt at `y`.
    private func change(_ y: [Double]) throws(ChemError) -> [Double] {
        let temperature = y[0], fractions = y.dropFirst()
        let moles = zip(fractions, weights).map { $0 / $1 }, total = moles.reduce(0, +)
        let density = pressure / (ChemKinetics.gasConstant * temperature * total)
        let made = try kinetics.netProduction(temperature: temperature, pressure: pressure, moleFractions: moles.map { $0 / total })
        var (heat, capacity) = (0.0, 0.0)
        for (index, species) in kinetics.mechanism.species.enumerated() {
            heat += 1000 * (try species.thermo.enthalpy(temperature)) * made[index]
            capacity += moles[index] * 1000 * (try species.thermo.heatCapacity(temperature))
        }
        return [-heat / (density * capacity)] + made.indices.map { made[$0] * weights[$0] / density }
    }

    /// ∂(change)/∂y by forward differences.
    private func differences(_ y: [Double], _ base: [Double]) throws(ChemError) -> [[Double]] {
        var columns: [[Double]] = []
        for j in y.indices {
            let delta = 1e-7 * max(abs(y[j]), j == 0 ? 1 : 1e-8)
            var moved = y
            moved[j] += delta
            columns.append(zip(try change(moved), base).map { ($0 - $1) / delta })
        }
        return y.indices.map { i in columns.map { $0[i] } }
    }

    /// LU with partial pivoting: the factors in one matrix, and the rows' order.
    private static func decompose(_ matrix: [[Double]]) -> ([[Double]], [Int]) {
        var (a, order) = (matrix, Array(matrix.indices))
        for k in a.indices {
            let pivot = (k..<a.count).max { abs(a[$0][k]) < abs(a[$1][k]) } ?? k
            a.swapAt(k, pivot)
            order.swapAt(k, pivot)
            for i in (k + 1)..<a.count where a[i][k] != 0 {
                a[i][k] /= a[k][k]
                for j in (k + 1)..<a.count { a[i][j] -= a[i][k] * a[k][j] }
            }
        }
        return (a, order)
    }

    private static func solve(_ factors: [[Double]], _ order: [Int], _ right: [Double]) -> [Double] {
        var x = order.map { right[$0] }
        for i in x.indices { for j in 0..<i { x[i] -= factors[i][j] * x[j] } }
        for i in x.indices.reversed() {
            for j in (i + 1)..<x.count { x[i] -= factors[i][j] * x[j] }
            x[i] /= factors[i][i]
        }
        return x
    }
}
