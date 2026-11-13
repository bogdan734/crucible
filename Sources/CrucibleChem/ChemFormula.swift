import Foundation

/// What a formula alone says of a fuel known by its analysis, "C19H36O2" or "CH1.9O0.02": its heating value by Boie's rule and its
/// heat capacities from the atoms in a gram of it (`docs/research/2026-11-13-chem-own-substance-material-note.md` §6). A formula has no
/// boiling point: whether it is a liquid is said, and a liquid's density and heat of evaporation are typed.
public struct ChemFormula: Sendable {
    /// A liquid's typed numbers: kg/m³ at 293.15 K and J/kg at 298.15 K.
    public struct Liquid: Equatable, Sendable {
        public var density: Double
        public var evaporationHeat: Double

        public init(density: Double, evaporationHeat: Double) {
            (self.density, self.evaporationHeat) = (density, evaporationHeat)
        }
    }

    public let atoms: [ChemElement: Double]
    public let liquid: Liquid?
    public private(set) var values: [ChemProperty: ChemEstimate] = [:]
    /// The gas's heat capacity over R, five coefficients a range, over `Self.ranges`.
    private let heatCapacityFit: [[Double]]

    /// Where the two quartics of the heat capacity meet, K; above the knee it is led to its classical limit as a structure's is.
    static let middle = 500.0
    static var ranges: [Double] { [200, middle, ChemEstimates.knee, ChemEstimates.top] }

    /// kg/mol.
    public var molarMass: Double { atoms.reduce(0) { $0 + $1.key.atomicMass * $1.value } }

    /// The atoms of a formula written as text; an element may come more than once, as in CH3OH, and its number may be a fraction.
    public static func read(_ text: String) throws(ChemStructure.Problem) -> [ChemElement: Double] {
        typealias Problem = ChemStructure.Problem
        let characters = Array(text.filter { $0 != " " })
        var (atoms, index): ([ChemElement: Double], Int) = ([:], 0)
        while index < characters.count {
            let symbol = index + 1 < characters.count && characters[index] == "C" && characters[index + 1] == "l" ? "Cl" : String(characters[index])
            // One letter, or Cl: the table's argon and helium, of two letters, are never read.
            guard let element = ChemElement(rawValue: symbol) else {
                throw Problem("'\(characters[index])' is not read in a formula: the elements are C, H, O, N and Cl")
            }
            index += symbol.count
            var end = index
            while end < characters.count, characters[end].isNumber || characters[end] == "." { end += 1 }
            let written = String(characters[index..<end])
            guard let number = written.isEmpty ? 1 : Double(written) else { throw Problem("'\(written)' is no number of atoms") }
            guard number > 0 else { throw Problem("a number of atoms must be above 0") }
            atoms[element, default: 0] += number
            index = end
        }
        guard atoms[.C] != nil else { throw Problem("the estimates from a formula are for compounds of carbon") }
        return atoms
    }

    /// Boie's higher heating value, J/kg, from the shares of the elements by mass (Perry's Chemical Engineers' Handbook, 9th ed.,
    /// as the `chemicals` library states it).
    static func boie(massShares share: [ChemElement: Double]) -> Double {
        (34.73 * share[.C, default: 0] + 115.1 * share[.H, default: 0] + 2.9 * share[.N, default: 0] - 10.8 * share[.O, default: 0]) * 1e6
    }

    /// Lastovka and Shaw's heat capacity of the ideal gas, J/(g·K), from the moles of atoms in a gram: the form for all but cyclic
    /// aliphatics, which a formula cannot tell.
    static func lastovkaShaw(_ temperature: Double, atomsPerGram alpha: Double) -> Double {
        func einstein(_ theta: Double) -> Double {
            let x = exp(-theta / temperature)
            return (theta / temperature) * (theta / temperature) * x / ((1 - x) * (1 - x))
        }
        let term = 1.25 + (0.58 - 1.25) / (1 + exp((alpha - 0.17338003) / 0.014))
        return term + (0.73917383 + 8.88308889 * alpha) * einstein(1188.28051 + 1813.04613 * alpha)
            + (0.0483019 + 4.35656721 * alpha) * einstein(2897.01927 + 5987.80407 * alpha)
    }

    /// The quartic through `function` at the five Chebyshev points of `low` to `high`, as the coefficients of 1, T … T⁴: Newton's
    /// divided differences in x = (T − middle)/half, then the powers of x opened into those of T.
    static func chebyshev(_ function: (Double) -> Double, from low: Double, to high: Double) -> [Double] {
        let middle = (low + high) / 2, half = (high - low) / 2
        let points = (0..<5).map { cos(Double(2 * $0 + 1) * .pi / 10) }
        var table = points.map { function(middle + half * $0) }
        for level in 1..<5 {
            for k in stride(from: 4, through: level, by: -1) { table[k] = (table[k] - table[k - 1]) / (points[k] - points[k - level]) }
        }
        var inX = [Double](repeating: 0, count: 5)
        for k in stride(from: 4, through: 0, by: -1) {
            let shifted = [0] + inX.prefix(4)
            inX = (0..<5).map { shifted[$0] - points[k] * inX[$0] }
            inX[0] += table[k]
        }
        var out = [Double](repeating: 0, count: 5)
        for (power, coefficient) in inX.enumerated() {
            var binomial = 1.0
            for term in 0...power {
                out[term] += coefficient * binomial * pow(-middle, Double(power - term)) / pow(half, Double(power))
                binomial = binomial * Double(power - term) / Double(term + 1)
            }
        }
        return out
    }

    /// `text` as a formula; `liquid` for a liquid, nil for a gas; `lowerHeatingValue`, J/kg of the substance as it stands, when it is
    /// known: without it Boie's rule gives one, good to 3 % (a tenth from 45 % of oxygen by mass), and refuses a formula with both
    /// nitrogen and oxygen, which may be a nitro compound's, and one with chlorine, for which it has no term.
    public init(_ text: String, liquid: Liquid?, lowerHeatingValue: Double? = nil) throws(ChemStructure.Problem) {
        typealias Problem = ChemStructure.Problem
        let atoms = try Self.read(text)
        (self.atoms, self.liquid) = (atoms, liquid)
        let molar = atoms.reduce(0) { $0 + $1.key.atomicMass * $1.value }, grams = molar * 1000
        let count = atoms.values.reduce(0, +), alpha = count / grams
        let plain = atoms.keys.allSatisfy { $0 == .C || $0 == .H }

        func heat(_ temperature: Double) -> Double { Self.lastovkaShaw(temperature, atomsPerGram: alpha) * grams / NASA7.gasConstant }
        // Two quartics follow the rule within a thousandth; one misses by up to 5 %.
        let cold = Self.chebyshev(heat, from: 200, to: Self.middle), warm = Self.chebyshev(heat, from: Self.middle, to: ChemEstimates.knee)
        heatCapacityFit = [cold, warm, ChemEstimates.lead(from: ChemEstimates.polynomial(warm, ChemEstimates.knee), atoms: count)]
        let gasHeat = NASA7.gasConstant * ChemEstimates.polynomial(cold, 298.15)
        values[.heatCapacityGas] = ChemEstimate(gasHeat, spread: (plain ? 0.05 : 0.15) * gasHeat)

        let formed: ChemEstimate
        do {
            let burnt = try ChemFuel.productsEnthalpy(carbon: atoms[.C, default: 0], hydrogen: atoms[.H, default: 0])
            if let lowerHeatingValue {
                formed = .typed(burnt + lowerHeatingValue * molar)
            } else {
                guard atoms[.N] == nil || atoms[.O] == nil else {
                    throw Problem("a formula with both nitrogen and oxygen may be a nitro compound, which the heating-value rule misses by a third: type its heating value")
                }
                guard atoms[.Cl] == nil else { throw Problem("the heating-value rule has no term for chlorine: type the heating value") }
                let shares = Dictionary(uniqueKeysWithValues: atoms.map { ($0.key, $0.key.atomicMass * $0.value / molar) })
                let higher = Self.boie(massShares: shares)
                // The water the hydrogen makes is steam in the lower heating value.
                let lower = higher * molar - (try ChemFuel.waterEvaporation()) * atoms[.H, default: 0] / 2
                formed = ChemEstimate(burnt + lower, spread: (shares[.O, default: 0] >= 0.45 ? 0.10 : 0.03) * higher * molar)
            }
        } catch let error as Problem {
            throw error
        } catch {
            throw Problem("\(error)")
        }
        guard let liquid else {
            values[.formationEnthalpy] = formed
            return
        }
        values[.formationEnthalpyLiquid] = formed
        values[.formationEnthalpy] = ChemEstimate(formed.value + liquid.evaporationHeat * molar, spread: formed.spread)
        values[.density] = .typed(liquid.density)
        values[.evaporationHeat] = .typed(liquid.evaporationHeat * molar)
        let liquidHeat = ChemEstimates.dadgostarShaw(298.15, atomsPerGram: alpha) * grams
        values[.heatCapacityLiquid] = ChemEstimate(liquidHeat, spread: (plain ? 0.10 : 0.25) * liquidHeat)
    }

    /// The substance the formula makes, to stand beside the table's: its gas by NASA's fit, without an entropy, and its liquid when
    /// it was said to be one. Each number keeps how it was got in `estimated`.
    public func substance(name: String, aliases: [String] = []) -> ChemSubstance {
        let molar = molarMass
        var body: ChemLiquid?
        if let liquid, let heat = values[.heatCapacityLiquid] {
            body = ChemLiquid(
                density: liquid.density, evaporationHeat: liquid.evaporationHeat, heatCapacity: heat.value / molar,
                source: "density and heat of evaporation as typed; heat capacity by Dadgostar and Shaw from the formula")
        }
        return ChemSubstance(
            name: name, aliases: aliases, formula: atoms,
            gas: values[.formationEnthalpy].map { ChemEstimates.gas(heatCapacityFit, ranges: Self.ranges, formation: $0.value, entropy: nil) }, liquid: body,
            source: "a substance of one's own known by its formula: heating value by Boie unless typed, heat capacities from its atoms", estimated: values)
    }
}
