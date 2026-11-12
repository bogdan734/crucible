import Foundation

/// Chemical equilibrium of ideal gases by element potentials (Reynolds' STANJAN; Gordon and McBride, NASA RP-1311): each species'
/// mole fraction is exp(−μ°/RT − ln(p/p°) + Σ a·λ), and Newton's method finds the potentials λ of the elements and the total moles
/// that keep the atoms and make the fractions add to one. That is the least Gibbs energy at the temperature and pressure given.
public enum ChemEquilibrium {
    /// Pa: the standard pressure of the fits.
    public static let standardPressure = 1e5

    private static let mostSteps = 500

    /// Where a solve ended, to start the next one near: the potentials of the elements given (over RT), the log of the total moles,
    /// and the temperature, K.
    public struct Guess: Equatable, Sendable {
        var potentials: [Double]
        var logTotal: Double
        var temperature: Double
    }

    /// Moles of each of `species` at equilibrium, by name, for `atoms` moles of each element at `temperature` (K) and `pressure` (Pa).
    /// Species with an element that is not given are left out.
    public static func solve(atoms: [ChemElement: Double], species: [ChemSubstance], temperature: Double, pressure: Double) throws(ChemError) -> [String: Double] {
        var guess: Guess?
        return try solve(atoms: atoms, species: species, temperature: temperature, pressure: pressure, guess: &guess)
    }

    /// As `solve`, starting from `guess` when it is of the same atoms, and leaving there where this one ended: a table of
    /// neighbouring states takes a few steps each.
    public static func solve(
        atoms: [ChemElement: Double], species: [ChemSubstance], temperature: Double, pressure: Double, guess: inout Guess?
    ) throws(ChemError) -> [String: Double] {
        let elements = ChemElement.allCases.filter { atoms[$0, default: 0] > 0 }
        let gases = species.compactMap { substance in
            substance.gas.flatMap { fit in substance.formula.keys.allSatisfy { atoms[$0, default: 0] > 0 } ? (substance, fit) : nil }
        }
        for element in elements where !gases.contains(where: { $0.0.formula[element, default: 0] > 0 }) { throw ChemError.noCarrier(element) }
        let pressureTerm = log(pressure / standardPressure)
        var potential: [Double] = []
        for (_, fit) in gases { potential.append(try fit.gibbs(temperature) / (NASA7.gasConstant * temperature) + pressureTerm) }
        let counts = gases.map { substance, _ in elements.map { substance.formula[$0, default: 0] } }
        let given = elements.map { atoms[$0, default: 0] }
        let scale = given.reduce(0, +)
        let (l, n) = (elements.count, gases.count)

        // Start where every species has the same fraction, as near as potentials of the elements allow (least squares).
        let target = potential.map { $0 - log(Double(n)) }
        let normal = (0..<l).map { i in (0..<l).map { k in (0..<n).reduce(0) { $0 + counts[$1][i] * counts[$1][k] } } }
        let right = (0..<l).map { i in (0..<n).reduce(0) { $0 + counts[$1][i] * target[$1] } }
        func fractions(_ lambda: [Double]) -> [Double] {
            (0..<n).map { j in exp(min(700, -potential[j] + (0..<l).reduce(0) { $0 + counts[j][$1] * lambda[$1] })) }
        }
        var lambda: [Double], logTotal: Double, x: [Double]
        if let guess, guess.potentials.count == l {
            // The potentials are chemical potentials over RT: at another temperature they scale nearly as 1/T.
            (lambda, logTotal) = (guess.potentials.map { $0 * guess.temperature / temperature }, guess.logTotal)
            x = fractions(lambda)
        } else {
            lambda = pseudoSolve(normal, right)
            x = fractions(lambda)
            logTotal = log(scale / (0..<n).reduce(0) { sum, j in sum + x[j] * counts[j].reduce(0, +) })
        }

        for _ in 0..<mostSteps {
            let total = exp(logTotal)
            let held = (0..<l).map { i in (0..<n).reduce(0) { $0 + counts[$1][i] * x[$1] } }
            var residual = (0..<l).map { (total * held[$0] - given[$0]) / scale }
            residual.append(x.reduce(0, +) - 1)
            if residual.allSatisfy({ abs($0) < tolerance }) {
                guess = Guess(potentials: lambda, logTotal: logTotal, temperature: temperature)
                return Dictionary(uniqueKeysWithValues: zip(gases.map(\.0.name), x.map { $0 * total }))
            }
            // The sum of the fractions is weighed as the atoms are, so that the system is symmetric; a species far below the others
            // makes it nearly singular in the direction only that species feels, and that direction is left alone.
            let weight = total / scale
            var jacobian = (0..<l).map { i in
                (0..<l).map { k in weight * (0..<n).reduce(0) { $0 + counts[$1][i] * counts[$1][k] * x[$1] } } + [weight * held[i]]
            }
            jacobian.append(held.map { weight * $0 } + [0])
            residual[l] *= weight
            let step = pseudoSolve(jacobian, residual.map { -$0 })
            // Damped: no potential or log of the total moves more than 2 in one step.
            let damping = min(1, 2 / (step.map(abs).max() ?? 1))
            lambda = (0..<l).map { lambda[$0] + damping * step[$0] }
            logTotal += damping * step[l]
            x = fractions(lambda)
        }
        throw ChemError.noEquilibrium
    }

    /// The temperature `reactants` reach burnt at `pressure` (Pa) with no heat lost, and the moles of the products at equilibrium there.
    public static func adiabatic(reactants: [ChemReactant], pressure: Double, products: [ChemSubstance]) throws(ChemError) -> (temperature: Double, moles: [String: Double]) {
        var atoms: [ChemElement: Double] = [:]
        var enthalpy = 0.0
        for reactant in reactants {
            if reactant.liquid {
                guard reactant.temperature == 298.15 else { throw ChemError.warmLiquid(reactant.substance.name) }
                enthalpy += reactant.moles * (try reactant.substance.formationEnthalpy(asLiquid: true))
            } else {
                guard let fit = reactant.substance.gas else { throw ChemError.noGas(reactant.substance.name) }
                enthalpy += reactant.moles * (try fit.enthalpy(reactant.temperature))
            }
            for (element, count) in reactant.substance.formula { atoms[element, default: 0] += reactant.moles * count }
        }
        let fits = products.compactMap(\.gas)
        let lowest = fits.compactMap(\.ranges.first).max() ?? .nan, highest = fits.compactMap(\.ranges.last).min() ?? .nan
        func excess(_ temperature: Double) throws(ChemError) -> (Double, [String: Double]) {
            let moles = try solve(atoms: atoms, species: products, temperature: temperature, pressure: pressure)
            var held = 0.0
            for (name, count) in moles {
                guard let fit = products.first(where: { $0.name == name })?.gas else { throw ChemError.noGas(name) }
                held += count * (try fit.enthalpy(temperature))
            }
            return (held - enthalpy, moles)
        }
        // False position with Illinois' halving between the ends of the fits: the products' enthalpy rises with temperature.
        var (cold, hot) = (lowest + 1, highest)
        let (startExcess, startMoles) = try excess(cold)
        guard startExcess <= 0 else { return (cold, startMoles) }
        var coldExcess = startExcess, hotExcess = try excess(hot).0
        guard hotExcess >= 0 else { throw ChemError.outOfRange(temperature: highest, lowest: lowest, highest: highest) }
        var side = 0
        for _ in 0..<200 {
            let middle = (cold * hotExcess - hot * coldExcess) / (hotExcess - coldExcess)
            let (middleExcess, middleMoles) = try excess(middle)
            if abs(middleExcess) < 1e-9 * abs(enthalpy) + 1e-6 || hot - cold < 1e-9 { return (middle, middleMoles) }
            if middleExcess < 0 {
                (cold, coldExcess) = (middle, middleExcess)
                if side == -1 { hotExcess /= 2 }
                side = -1
            } else {
                (hot, hotExcess) = (middle, middleExcess)
                if side == 1 { coldExcess /= 2 }
                side = 1
            }
        }
        throw ChemError.noEquilibrium
    }

    /// How closely the atoms and the fractions must add up, as a share of all the atoms.
    private static let tolerance = 1e-12

    /// Below this share of the largest eigenvalue a direction is rounding, not information: well under `tolerance`, so that a species
    /// still large enough to spoil the sums is always moved.
    private static let cutoff = 1e-14

    /// x of the symmetric `matrix` · x = `right` with the least length: Jacobi's rotations find the eigenvectors, and the directions
    /// whose eigenvalues are below `cutoff` of the largest get no share of x.
    static func pseudoSolve(_ matrix: [[Double]], _ right: [Double]) -> [Double] {
        var a = matrix
        let size = right.count
        var vectors = (0..<size).map { i in (0..<size).map { $0 == i ? 1.0 : 0 } }
        for _ in 0..<100 {
            let off = (0..<size).reduce(0) { sum, p in sum + ((p + 1)..<size).reduce(0) { $0 + a[p][$1] * a[p][$1] } }
            let whole = (0..<size).reduce(0) { sum, p in sum + (0..<size).reduce(0) { $0 + a[p][$1] * a[p][$1] } }
            if off <= 1e-30 * whole { break }
            for p in 0..<size {
                for q in (p + 1)..<size where a[p][q] != 0 {
                    let theta = (a[q][q] - a[p][p]) / (2 * a[p][q])
                    let t = (theta >= 0 ? 1.0 : -1.0) / (abs(theta) + (theta * theta + 1).squareRoot())
                    let c = 1 / (t * t + 1).squareRoot(), s = t * c
                    for k in 0..<size {
                        let (kp, kq) = (a[k][p], a[k][q])
                        a[k][p] = c * kp - s * kq
                        a[k][q] = s * kp + c * kq
                    }
                    for k in 0..<size {
                        let (pk, qk) = (a[p][k], a[q][k])
                        a[p][k] = c * pk - s * qk
                        a[q][k] = s * pk + c * qk
                    }
                    for k in 0..<size {
                        let (vp, vq) = (vectors[k][p], vectors[k][q])
                        vectors[k][p] = c * vp - s * vq
                        vectors[k][q] = s * vp + c * vq
                    }
                }
            }
        }
        let largest = (0..<size).map { abs(a[$0][$0]) }.max() ?? 0
        var x = [Double](repeating: 0, count: size)
        for e in 0..<size where abs(a[e][e]) > cutoff * largest {
            let along = (0..<size).reduce(0) { $0 + vectors[$1][e] * right[$1] } / a[e][e]
            for k in 0..<size { x[k] += along * vectors[k][e] }
        }
        return x
    }
}
