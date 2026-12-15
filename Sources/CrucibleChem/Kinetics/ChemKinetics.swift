import Foundation

/// The rates of a mechanism's reactions in an ideal gas, as Cantera works them: each reaction's forward rate constant by Arrhenius,
/// times the third bodies' concentration for a three-body reaction, or between its low- and high-pressure limits by Lindemann's
/// or Troe's falloff; its reverse one through the equilibrium constant of the species' NASA-7 thermo at one atmosphere; its rate of
/// progress the forward constant times the reactants' concentrations to their coefficients less the reverse one times the
/// products'; and each species made at the sum of its coefficients times the rates of progress.
public struct ChemKinetics: Sendable {
    public let mechanism: ChemMechanism

    /// J/(kmol K), Cantera's, and the pressure the thermo is standard at, Pa.
    static let gasConstant = 8314.462618, standardPressure = 101_325.0

    /// Each reaction with its species as indices: (species, coefficient) going in and coming out, the coefficients' change, each
    /// species' efficiency as a third body, and its rates as ln A, b and Ea / R, the forward or high one first.
    private struct Compiled: Sendable {
        let reactants: [(Int, Double)]
        let products: [(Int, Double)]
        let change: Double
        let efficiencies: [Double]?
        let rate: SIMD3<Double>
        let low: SIMD3<Double>?
    }

    private let compiled: [Compiled]

    public init(_ mechanism: ChemMechanism) {
        self.mechanism = mechanism
        let index = Dictionary(uniqueKeysWithValues: mechanism.species.enumerated().map { ($1.name, $0) })
        compiled = mechanism.reactions.map { reaction in
            // In the order of the species, not of the dictionary, which changes from one run to the next and with it the last digit.
            let reactants = reaction.reactants.compactMap { name, coefficient in index[name].map { ($0, coefficient) } }.sorted { $0.0 < $1.0 }
            let products = reaction.products.compactMap { name, coefficient in index[name].map { ($0, coefficient) } }.sorted { $0.0 < $1.0 }
            let efficiencies = reaction.kind == .elementary ? nil : mechanism.species.map { reaction.efficiencies?[$0.name] ?? reaction.defaultEfficiency ?? 1 }
            func logarithmic(_ rate: [Double]) -> SIMD3<Double> { SIMD3(log(rate[0]), rate[1], rate[2] / Self.gasConstant) }
            return Compiled(
                reactants: reactants, products: products, change: reaction.products.values.reduce(0, +) - reaction.reactants.values.reduce(0, +),
                efficiencies: efficiencies, rate: logarithmic(reaction.rate), low: reaction.low.map(logarithmic))
        }
    }

    /// kmol/(m³ s) each species is made at, in the mechanism's order, at `temperature` K, `pressure` Pa and `moleFractions`;
    /// outside a species' thermo it throws.
    public func netProduction(temperature: Double, pressure: Double, moleFractions: [Double]) throws(ChemError) -> [Double] {
        let total = pressure / (Self.gasConstant * temperature), concentrations = moleFractions.map { $0 * total }
        let (logT, inverse, logStandard) = (log(temperature), 1 / temperature, log(Self.standardPressure / (Self.gasConstant * temperature)))
        // Each species' standard Gibbs energy over RT, for the equilibrium constants.
        let gibbs = try mechanism.species.map { species throws(ChemError) in try species.thermo.gibbs(temperature) / (NASA7.gasConstant * temperature) }
        /// The product of the concentrations to their coefficients, whole coefficients by multiplying.
        func product(_ terms: [(Int, Double)]) -> Double {
            terms.reduce(1) { value, term in
                let c = concentrations[term.0]
                return value * (term.1 == 1 ? c : term.1 == 2 ? c * c : pow(c, term.1))
            }
        }
        var made = [Double](repeating: 0, count: mechanism.species.count)
        for (reaction, compiled) in zip(mechanism.reactions, compiled) {
            let rate = compiled.rate
            var forward = exp(rate.x + rate.y * logT - rate.z * inverse)
            let third = compiled.efficiencies.map { efficiencies in
                var sum = 0.0
                for index in efficiencies.indices { sum += efficiencies[index] * concentrations[index] }
                return sum
            }
            switch reaction.kind {
            case .elementary: break
            case .threeBody: forward *= third ?? 0
            case .lindemann, .troe:
                let low = compiled.low ?? SIMD3()
                let reduced = exp(low.x + low.y * logT - low.z * inverse) * (third ?? 0) / forward
                forward *= reduced / (1 + reduced) * (reaction.kind == .troe ? Self.troe(reaction.troe ?? [], temperature, reduced) : 1)
            }
            var progress = forward * product(compiled.reactants)
            if reaction.reversible {
                let change = compiled.products.reduce(0) { $0 + $1.1 * gibbs[$1.0] } - compiled.reactants.reduce(0) { $0 + $1.1 * gibbs[$1.0] }
                // Kc = exp(−ΔG°/RT) (p° / RT)^Δν, so the reverse constant is the forward one over it.
                progress -= forward * exp(change - compiled.change * logStandard) * product(compiled.products)
            }
            for (species, coefficient) in compiled.reactants { made[species] -= coefficient * progress }
            for (species, coefficient) in compiled.products { made[species] += coefficient * progress }
        }
        return made
    }

    /// Troe's broadening of the falloff at `temperature` and reduced pressure `reduced`: F_cent = (1 − a) e^(−T/T***) + a e^(−T/T*)
    /// + e^(−T**/T), and log F = log F_cent / (1 + ((log P_r + c) / (n − 0.14 (log P_r + c)))²), c = −0.4 − 0.67 log F_cent,
    /// n = 0.75 − 1.27 log F_cent.
    static func troe(_ coefficients: [Double], _ temperature: Double, _ reduced: Double) -> Double {
        let a = coefficients[0], (t3, t1) = (coefficients[1], coefficients[2])
        var centre = (1 - a) * exp(-temperature / t3) + a * exp(-temperature / t1)
        if coefficients.count > 3 { centre += exp(-coefficients[3] / temperature) }
        let logCentre = log10(max(centre, 1e-300)), logReduced = log10(max(reduced, 1e-300))
        let (c, n) = (-0.4 - 0.67 * logCentre, 0.75 - 1.27 * logCentre)
        let f = (logReduced + c) / (n - 0.14 * (logReduced + c))
        return pow(10, logCentre / (1 + f * f))
    }
}
