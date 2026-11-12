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

        func fractions(_ lambda: [Double]) -> [Double] {
            (0..<n).map { j in exp(min(700, -potential[j] + (0..<l).reduce(0) { $0 + counts[j][$1] * lambda[$1] })) }
        }
        var lambda: [Double], logTotal: Double, x: [Double]
        if let guess, guess.potentials.count == l {
            // The potentials are chemical potentials over RT: at another temperature they scale nearly as 1/T.
            (lambda, logTotal) = (guess.potentials.map { $0 * guess.temperature / temperature }, guess.logTotal)
            x = fractions(lambda)
        } else {
            // Start from the species a cold gas would be, the least Gibbs energy without the mixing: the potentials of the elements
            // make those species' fractions what the linear program gives, and every other species follows from them.
            guard let moles = linearStart(costs: potential, counts: counts, given: given.map { $0 / scale }) else { throw ChemError.noEquilibrium }
            let total = moles.reduce(0, +)
            let present = (0..<n).filter { moles[$0] > 0 }
            // A species the program leaves at nothing still sits in its basis: a trace far below the rest stands for it.
            let target = present.map { potential[$0] + log(max(moles[$0], 1e-10 * total) / total) }
            let normal = (0..<l).map { i in (0..<l).map { k in present.reduce(0) { $0 + counts[$1][i] * counts[$1][k] } } }
            let right = (0..<l).map { i in present.indices.reduce(0) { $0 + counts[present[$1]][i] * target[$1] } }
            lambda = pseudoSolve(normal, right)
            x = fractions(lambda)
            logTotal = log(total * scale)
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
        return try adiabatic(atoms: atoms, enthalpy: enthalpy, pressure: pressure, products: products)
    }

    /// The temperature `atoms` moles of each element holding `enthalpy` J reach at equilibrium at `pressure` (Pa), and the moles of
    /// `products` there: a flame whose reactants' enthalpy is given as it is assigned, such as a cryogenic propellant's.
    public static func adiabatic(
        atoms: [ChemElement: Double], enthalpy: Double, pressure: Double, products: [ChemSubstance]
    ) throws(ChemError) -> (temperature: Double, moles: [String: Double]) {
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

    /// The moles of each species, for `given` atoms of each element, that give the least Σ costs·moles: the linear program of a gas
    /// so cold that the mixing does not count, solved by the simplex method in two phases with Bland's rule. Every species the
    /// solution uses is in it, at nothing when the vertex is degenerate, so `moles` is above 0 exactly for those. Nil when the atoms
    /// cannot be made of the species.
    static func linearStart(costs: [Double], counts: [[Double]], given: [Double]) -> [Double]? {
        let (n, l) = (costs.count, given.count), width = n + l, eps = 1e-12
        // [A | I | b], the artificial variables first in the basis.
        var rows = (0..<l).map { i in (0..<n).map { counts[$0][i] } + (0..<l).map { $0 == i ? 1.0 : 0 } + [given[i]] }
        var basis = (0..<l).map { n + $0 }
        func pivot(_ row: Int, _ column: Int) {
            let lead = rows[row][column]
            rows[row] = rows[row].map { $0 / lead }
            for other in 0..<l where other != row && rows[other][column] != 0 {
                let factor = rows[other][column]
                rows[other] = zip(rows[other], rows[row]).map { $0 - factor * $1 }
            }
            basis[row] = column
        }
        /// Pivots until no column that may enter lowers `cost`; false when that does not end.
        func minimise(_ cost: [Double], entering allowed: Int) -> Bool {
            for _ in 0..<1000 {
                let entering = (0..<allowed).first { j in
                    !basis.contains(j) && cost[j] - (0..<l).reduce(0) { $0 + cost[basis[$1]] * rows[$1][j] } < -1e-9
                }
                guard let column = entering else { return true }
                var leaving: Int?
                for row in 0..<l where rows[row][column] > eps {
                    let ratio = rows[row][width] / rows[row][column]
                    if let best = leaving {
                        let bestRatio = rows[best][width] / rows[best][column]
                        if ratio < bestRatio - eps || (abs(ratio - bestRatio) <= eps && basis[row] < basis[best]) { leaving = row }
                    } else {
                        leaving = row
                    }
                }
                guard let row = leaving else { return false }
                pivot(row, column)
            }
            return false
        }
        // Phase one: drive the artificial variables to nothing; whatever is left of them, the atoms cannot be made.
        guard minimise(Array(repeating: 0, count: n) + Array(repeating: 1, count: l), entering: width),
            (0..<l).allSatisfy({ basis[$0] < n || rows[$0][width] < 1e-9 })
        else { return nil }
        for row in 0..<l where basis[row] >= n {
            if let column = (0..<n).first(where: { !basis.contains($0) && abs(rows[row][$0]) > 1e-9 }) { pivot(row, column) }
        }
        // Phase two: the least cost, the artificial variables never entering again.
        guard minimise(costs + Array(repeating: 0, count: l), entering: n) else { return nil }
        var moles = [Double](repeating: 0, count: n)
        for row in 0..<l where basis[row] < n { moles[basis[row]] = max(rows[row][width], 0) }
        // A species in the basis at nothing is still the cold gas's: it gets the least positive amount, for the start to see it.
        for row in 0..<l where basis[row] < n && moles[basis[row]] == 0 { moles[basis[row]] = .leastNonzeroMagnitude }
        return moles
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
