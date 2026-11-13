import Foundation

extension ChemEstimates {
    /// Where Joback's cubic for the gas's heat capacity hands over to the lead toward the classical limit, and where that limit is
    /// reached, K.
    static let (knee, top) = (1200.0, 6000.0)

    /// The groups that give a hydrogen to a hydrogen bond: their liquids hold more heat than corresponding states allow for.
    static let donors: Set<ChemGroup> = [.alcohol, .phenol, .acid, .primaryAmine, .secondaryAmine, .ringSecondaryAmine, .imino]
    /// The groups with a strong dipole, whose liquids' heat capacity the rule misses more widely.
    static let dipoles: Set<ChemGroup> = [.nitro, .nitrile]

    /// The entropy of each element as it stands at 298.15 K and 1 bar, J/(mol·K) per atom: graphite, and half of H₂, O₂, N₂ and Cl₂
    /// (CODATA key values, as remembered: не проверено).
    static let elementEntropy: [ChemElement: Double] = [.C: 5.740, .H: 65.340, .O: 102.576, .N: 95.8045, .Cl: 111.5405]

    /// Stein and Brown's correction of a boiling point summed from groups, K (J. Chem. Inf. Comput. Sci. 34 (1994) 581, as
    /// remembered: не проверено; what it does to long molecules is measured in the note).
    static func steinBrown(_ summed: Double) -> Double {
        summed <= 700 ? summed - 94.84 + 0.5577 * summed - 0.0007705 * summed * summed : summed + 282.7 - 0.5209 * summed
    }

    /// Lee and Kesler's acentric factor from the boiling point, K, and the critical point, K and Pa.
    static func acentric(boiling: Double, criticalTemperature: Double, criticalPressure: Double) -> Double {
        let theta = boiling / criticalTemperature
        let top = -log(criticalPressure / 101_325) - 5.92714 + 6.09648 / theta + 1.28862 * log(theta) - 0.169347 * pow(theta, 6)
        return top / (15.2518 - 15.6875 / theta - 13.4721 * log(theta) + 0.43577 * pow(theta, 6))
    }

    /// Dadgostar and Shaw's heat capacity of a liquid, J/(g·K), from the moles of atoms in a gram of it.
    static func dadgostarShaw(_ temperature: Double, atomsPerGram alpha: Double) -> Double {
        let square = alpha * alpha
        return 24.5 * (-0.3416 * alpha + 2.2671 * square) + (0.1064 * alpha - 0.3874 * square) * temperature
            + (-9.8231e-5 * alpha + 4.182e-4 * square) * temperature * temperature
    }

    /// a1 + a2 T + a3 T² + a4 T³ + a5 T⁴.
    static func polynomial(_ a: [Double], _ t: Double) -> Double { a[0] + t * (a[1] + t * (a[2] + t * (a[3] + t * a[4]))) }

    /// The gas's heat capacity over R in NASA's five coefficients, in two ranges: Joback's `cubic` (J/(mol·K) and its powers of K)
    /// up to the knee, then a cubic that leads it from its value there to the classical limit, 3N − 2 for `atoms` atoms (three
    /// translations, three rotations and every vibration awake), reached at the top. A cubic already over the limit at the knee stays
    /// level.
    static func heatCapacityFit(cubic: [Double], atoms: Double) -> (low: [Double], high: [Double]) {
        let low = cubic.map { $0 / NASA7.gasConstant } + [0]
        let atKnee = polynomial(low, knee), limit = 3 * atoms - 2
        let gap = max(limit - atKnee, 0), span = top - knee
        let level = gap > 0 ? limit : atKnee, cube = span * span * span
        return (low, [level - gap * top * top * top / cube, 3 * gap * top * top / cube, -3 * gap * top / cube, gap / cube, 0])
    }

    /// NASA's fit of the gas from the heat capacity's coefficients, the heat of formation, J/mol, and, when it is known, the entropy,
    /// J/(mol·K), both at 298.15 K: the upper range keeps the enthalpy and the entropy whole at the knee. Without an entropy the rows
    /// have six coefficients and the fit has none to give.
    static func gas(_ fit: (low: [Double], high: [Double]), formation: Double, entropy: Double?) -> NASA7 {
        /// h/(R) less a6, and s/R less a7.
        func enthalpy(_ a: [Double], _ t: Double) -> Double { t * (a[0] + t * (a[1] / 2 + t * (a[2] / 3 + t * (a[3] / 4 + t * a[4] / 5)))) }
        func entropyRise(_ a: [Double], _ t: Double) -> Double { a[0] * log(t) + t * (a[1] + t * (a[2] / 2 + t * (a[3] / 3 + t * a[4] / 4))) }
        var (low, high) = fit
        low.append(formation / NASA7.gasConstant - enthalpy(low, 298.15))
        high.append(low[5] + enthalpy(low, knee) - enthalpy(high, knee))
        if let entropy {
            low.append(entropy / NASA7.gasConstant - entropyRise(low, 298.15))
            high.append(low[6] + entropyRise(low, knee) - entropyRise(high, knee))
        }
        return NASA7(ranges: [200, knee, top], coefficients: [low, high])
    }
}
