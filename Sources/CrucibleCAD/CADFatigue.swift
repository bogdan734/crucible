import Foundation
import simd

/// What a fatigue study needs of a material, Pa: its ultimate strength and the endurance of a polished specimen loaded back and
/// forth for `enduranceCycles`.
public struct CADFatigueData: Equatable, Sendable {
    public var ultimate: Double
    public var endurance: Double
    public var enduranceCycles: Double
    /// Whether a stress under the endurance does no harm at all, as in steel and titanium; aluminium has no such limit, and its line
    /// goes on falling.
    public var limit: Bool
    /// A wrought aluminium alloy, whose roughness factor has its own base.
    public var aluminium: Bool
    /// Where the numbers come from, said with every answer.
    public var source: String
}

/// How the loads of a study that are not steady come and go: between `ratio` times themselves and themselves, again and again, all
/// together. The steady loads and gravity stay.
public struct CADCycle: Equatable, Sendable {
    /// The least load over the largest: −1 back and forth, 0 from nothing to full; below 1.
    public var ratio: Double
    /// The cycles the part must last; nil for ever (steel, titanium) or the endurance's own cycles (aluminium).
    public var cycles: Double?
    public var finish: CADFatigueRules.Finish
    /// A measured roughness `Rz`, µm, in place of the finish.
    public var roughness: Double?
    /// The share of parts that must last, percent: 50, 90, 95, 99 or 99.9.
    public var reliability: Double
    public var loading: CADFatigueRules.Loading?
    /// A residual stress at the surface, Pa, added to the mean: below 0 for a peened or rolled surface, above it for a welded one.
    public var residual: Double

    public init(
        ratio: Double, cycles: Double? = nil, finish: CADFatigueRules.Finish = .machined, roughness: Double? = nil, reliability: Double = 90,
        loading: CADFatigueRules.Loading? = nil, residual: Double = 0
    ) {
        self.ratio = ratio
        self.cycles = cycles
        self.finish = finish
        self.roughness = roughness
        self.reliability = reliability
        self.loading = loading
        self.residual = residual
    }

    /// What is wrong with the cycle before a solver sees it; nil when it can be used.
    public func problem() -> String? {
        if !(ratio.isFinite && ratio < 1) { return "ratio must be below 1: the least load over the largest, -1 back and forth, 0 from nothing to full" }
        if let cycles, !(cycles >= 1 && cycles.isFinite) { return "cycles must be a number of cycles, 1 or more" }
        if let roughness, !(roughness > 0 && roughness.isFinite) { return "roughness must be Rz in µm, above 0" }
        if CADFatigueRules.reliability(reliability) == nil { return "reliability must be 50, 90, 95, 99 or 99.9 percent" }
        if !residual.isFinite { return "residual stress must be a finite number of MPa" }
        return nil
    }
}

/// What a fatigue study found at the point of the part, two element sizes from every support, where the cycling harms it most.
public struct CADFatigue: Equatable, Sendable {
    /// Goodman's margin there: 1 / (σ_a/S + σ_m/R_m).
    public var safety: Double
    /// Where, metres; the amplitude and the mean there, Pa (the mean never below 0, the residual stress in it).
    public var at: SIMD3<Double>
    public var amplitude: Double
    public var mean: Double
    /// The fatigue strength the margin is against, Pa: the endurance after Marin's factors, or the strength at the cycles asked.
    public var strength: Double
    /// Marin's factors used.
    public var surface: Double
    public var sizeAndLoading: Double
    public var reliability: Double
    /// The yield strength over the largest stress of a cycle, there or anywhere away from the supports: below 1 it yields at once.
    public var yieldSafety: Double
    /// Cycles to failure at that point by Basquin's line; nil when it lasts for ever, under the endurance limit.
    public var life: Double?
    public var nodes: Int
    public var elements: Int
    /// The element size the mesh was made with, millimetres.
    public var meshSize: Double
    public var seconds: Double
}
