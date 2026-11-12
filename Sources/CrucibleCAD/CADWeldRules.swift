import Foundation

/// A steel weld's fatigue by EN 1993-1-9 (2005), as `docs/research/2026-11-12-s10-life-note.md` §2.4 gives it: the nominal stress
/// range against the detail category Δσ_C, its strength at 2·10⁶ cycles. Neither the steel's grade nor the mean stress counts: a weld
/// as it was welded already holds tension up to the yield. Pa and cycles; γ is the partial factor γ_Mf, 1.15 unless said.
public enum CADWeldRules {
    public static let partialFactor = 1.15

    /// Cycles to failure under a normal stress range: N = 2e6 (Δσ_C/(γΔσ))³ down to Δσ_D = 0.737 Δσ_C at 5e6 cycles, slope 5 below it
    /// to the cut-off Δσ_L = 0.549 Δσ_D at 1e8; nil under the cut-off, where the weld does not wear.
    public static func life(range: Double, category: Double, gamma: Double = partialFactor) -> Double? {
        let stress = gamma * range, limit = 0.737 * category
        if stress >= limit { return 2e6 * pow(category / stress, 3) }
        if stress < 0.549 * limit { return nil }
        return 5e6 * pow(limit / stress, 5)
    }

    /// Cycles to failure under a shear stress range: N = 2e6 (Δτ_C/(γΔτ))⁵ to the cut-off Δτ_L = 0.457 Δτ_C at 1e8; nil under it.
    public static func shearLife(range: Double, category: Double, gamma: Double = partialFactor) -> Double? {
        let stress = gamma * range
        if stress < 0.457 * category { return nil }
        return 2e6 * pow(category / stress, 5)
    }

    /// Cycles to failure under both at once, each cycle taking 1/N of each (Palmgren and Miner); the one that wears when the other does
    /// not, as it is; nil when neither wears.
    public static func combined(normal: Double?, shear: Double?) -> Double? {
        guard let normal else { return shear }
        guard let shear else { return normal }
        return 1 / (1 / normal + 1 / shear)
    }
}
