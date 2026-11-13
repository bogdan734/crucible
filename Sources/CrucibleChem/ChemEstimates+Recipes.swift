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

    /// The heat capacity over R above the knee, in NASA's five coefficients: a cubic that leads it from `atKnee` there to the classical
    /// limit, 3N − 2 for `atoms` atoms (three translations, three rotations and every vibration awake), reached at the top. A value
    /// already over the limit at the knee stays level.
    static func lead(from atKnee: Double, atoms: Double) -> [Double] {
        let limit = 3 * atoms - 2
        let gap = max(limit - atKnee, 0), span = top - knee
        let level = gap > 0 ? limit : atKnee, cube = span * span * span
        return [level - gap * top * top * top / cube, 3 * gap * top * top / cube, -3 * gap * top / cube, gap / cube, 0]
    }

    /// The gas's heat capacity over R in two ranges: Joback's `cubic` (J/(mol·K) and its powers of K) up to the knee, then the lead to
    /// the classical limit.
    static func heatCapacityFit(cubic: [Double], atoms: Double) -> [[Double]] {
        let low = cubic.map { $0 / NASA7.gasConstant } + [0]
        return [low, lead(from: polynomial(low, knee), atoms: atoms)]
    }

    /// NASA's fit of the gas from its heat capacity's five coefficients in each range (`ranges` holds the ranges' ends, the first
    /// range holding 298.15 K), the heat of formation, J/mol, and, when it is known, the entropy, J/(mol·K), both at 298.15 K: each
    /// range takes the enthalpy and the entropy up whole from the one below. Without an entropy the rows have six coefficients and
    /// the fit has none to give.
    static func gas(_ fit: [[Double]], ranges: [Double], formation: Double, entropy: Double?) -> NASA7 {
        /// h/R less a6, and s/R less a7.
        func enthalpy(_ a: [Double], _ t: Double) -> Double { t * (a[0] + t * (a[1] / 2 + t * (a[2] / 3 + t * (a[3] / 4 + t * a[4] / 5)))) }
        func entropyRise(_ a: [Double], _ t: Double) -> Double { a[0] * log(t) + t * (a[1] + t * (a[2] / 2 + t * (a[3] / 3 + t * a[4] / 4))) }
        var rows: [[Double]] = []
        for (index, five) in fit.enumerated() {
            guard let below = rows.last else {
                rows.append(five + [formation / NASA7.gasConstant - enthalpy(five, 298.15)] + (entropy.map { [$0 / NASA7.gasConstant - entropyRise(five, 298.15)] } ?? []))
                continue
            }
            let joint = ranges[index]
            var row = five + [below[5] + enthalpy(below, joint) - enthalpy(five, joint)]
            if entropy != nil { row.append(below[6] + entropyRise(below, joint) - entropyRise(five, joint)) }
            rows.append(row)
        }
        return NASA7(ranges: ranges, coefficients: rows)
    }
}
