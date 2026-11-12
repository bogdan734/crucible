import Foundation

/// The arithmetic of fatigue that needs no solver: how a material's endurance falls with its surface, its size, the way it is loaded
/// and the reliability asked for (Marin's factors), Goodman's line for a mean stress and Basquin's line for a life short of the
/// endurance. From Shigley, Mechanical Engineering Design, chapter 6, and the FKM guideline for a measured roughness, as
/// `docs/research/2026-11-12-s10-life-note.md` §2 sets them out; constants the note does not mark checked are from memory of those texts
/// (не проверено). Stresses in pascals.
public enum CADFatigueRules {
    /// How a surface was made, in Shigley's table of the surface factor.
    public enum Finish: String, CaseIterable, Sendable {
        case ground, machined, hotRolled = "hot-rolled", asForged = "as-forged"
    }

    /// Whether the peak is pulled and pushed or bent: the mesh cannot tell, so the call may.
    public enum Loading: String, Sendable {
        case axial, bending
    }

    /// Marin's surface factor `a R_m^b`, `R_m` in MPa, never above 1 (Shigley's table; checked against its check value 0.860).
    public static func surface(_ finish: Finish, ultimate: Double) -> Double {
        let (a, b): (Double, Double) =
            switch finish {
            case .ground: (1.58, -0.085)
            case .machined: (4.51, -0.265)
            case .hotRolled: (57.7, -0.718)
            case .asForged: (272, -0.995)
            }
        return min(1, a * pow(ultimate / 1e6, b))
    }

    /// The FKM guideline's factor for a measured roughness `rz`, µm: `1 − a_R lg(Rz) lg(2 R_m / R_m,N,min)`, `a_R = 0.22`, the base
    /// strength 400 MPa for steels and 133 MPa for wrought aluminium; 1 for a surface smoother than 1 µm.
    public static func roughness(rz: Double, ultimate: Double, aluminium: Bool) -> Double {
        guard rz > 1 else { return 1 }
        return min(1, 1 - 0.22 * log10(rz) * log10(2 * ultimate / (aluminium ? 133e6 : 400e6)))
    }

    /// Size and loading together. Pulled: 0.85, and no size effect. Bent or twisted: `1.24 d^−0.107` to 51 mm, `1.51 d^−0.157` above,
    /// never above 1, with `d = 0.808 √(h b)` of the part's two smaller sizes, mm. Not told which, the worse of the two.
    public static func sizeAndLoading(_ loading: Loading?, sizes: SIMD3<Double>) -> Double {
        let sorted = [sizes.x, sizes.y, sizes.z].sorted()
        let d = 0.808 * (sorted[0] * sorted[1]).squareRoot()
        let bent = min(1, d <= 51 ? 1.24 * pow(d, -0.107) : 1.51 * pow(d, -0.157))
        switch loading {
        case .axial?: return 0.85
        case .bending?: return bent
        case nil: return min(0.85, bent)
        }
    }

    /// The reliability factor for a share of parts that must last, percent (Shigley's table); nil for a share it does not have.
    public static func reliability(_ percent: Double) -> Double? {
        [50: 1, 90: 0.897, 95: 0.868, 99: 0.814, 99.9: 0.753][percent]
    }

    /// The share of the ultimate strength a part bears for a thousand cycles: 0.9 up to 70 kpsi (483 MPa), then Shigley's
    /// `1.06 − 2.8·10⁻³ S + 6.9·10⁻⁶ S²`, `S` in kpsi, falling to 0.77 at 200 kpsi.
    public static func lowCycleShare(ultimate: Double) -> Double {
        let kpsi = ultimate / 6.894757e6
        guard kpsi > 70 else { return 0.9 }
        return 1.06 - 2.8e-3 * kpsi + 6.9e-6 * kpsi * kpsi
    }

    /// Basquin's line `S = a N^b` from a thousand cycles to the endurance.
    public struct Line: Equatable, Sendable {
        public var a: Double
        public var b: Double

        public func strength(at cycles: Double) -> Double { a * pow(cycles, b) }
        public func cycles(at stress: Double) -> Double { pow(stress / a, 1 / b) }
    }

    /// The line through `(10³, f R_m)` and `(enduranceCycles, endurance)`.
    public static func line(ultimate: Double, endurance: Double, enduranceCycles: Double) -> Line {
        let early = lowCycleShare(ultimate: ultimate) * ultimate
        let b = log10(endurance / early) / log10(enduranceCycles / 1e3)
        return Line(a: early / pow(1e3, b), b: b)
    }

    /// Goodman's margin for an amplitude on a mean: `1 / (σ_a/S + σ_m/R_m)`; a mean below 0 counts as 0, compression earns no credit.
    public static func goodman(amplitude: Double, mean: Double, strength: Double, ultimate: Double) -> Double {
        let harm = amplitude / strength + max(mean, 0) / ultimate
        return harm > 0 ? 1 / harm : .infinity
    }

    /// The reversed stress that does as much harm as `amplitude` on `mean`: `σ_a / (1 − σ_m/R_m)`; infinite at or past the ultimate.
    public static func equivalentReversed(amplitude: Double, mean: Double, ultimate: Double) -> Double {
        let left = 1 - max(mean, 0) / ultimate
        return left > 0 ? amplitude / left : .infinity
    }
}
