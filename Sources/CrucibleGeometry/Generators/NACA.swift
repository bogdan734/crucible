import Foundation
import simd

/// NACA four- and five-digit sections (Abbott, von Doenhoff: Theory of Wing Sections, 1959, §6.4–6.6),
/// with the trailing edge closed (last thickness coefficient −0.1036 instead of −0.1015).
public enum NACA {
    public enum MeanLine: Equatable, Sendable {
        /// Camber `m` and its position `p`, both as fractions of the chord (NACA 2412: 0.02 and 0.4).
        case fourDigit(camber: Double, position: Double)
        /// The standard mean lines 210–250 for a design lift coefficient of 0.3, scaled linearly to `designLift`.
        case fiveDigit(line: Int, designLift: Double)
    }

    /// r and k1 of the five-digit mean lines for a design lift of 0.3 (Abbott and von Doenhoff, as tabulated in
    /// NASA TM 4741 by Ladson et al. 1996).
    public static let fiveDigitLines: [Int: (r: Double, k1: Double)] = [
        210: (0.0580, 361.4), 220: (0.1260, 51.640), 230: (0.2025, 15.957), 240: (0.2900, 6.643), 250: (0.3910, 3.230),
    ]

    /// Half thickness at `x` for a section of thickness `t`, both as fractions of the chord.
    public static func halfThickness(_ x: Double, thickness t: Double) -> Double {
        5 * t * (0.2969 * x.squareRoot() - 0.1260 * x - 0.3516 * x * x + 0.2843 * x * x * x - 0.1036 * x * x * x * x)
    }

    /// Height of the mean line at `x` and its slope.
    public static func meanLine(_ x: Double, _ line: MeanLine) -> (height: Double, slope: Double) {
        switch line {
        case let .fourDigit(m, p):
            guard m > 0, p > 0, p < 1 else { return (0, 0) }
            if x < p { return (m / (p * p) * (2 * p * x - x * x), 2 * m / (p * p) * (p - x)) }
            return (m / ((1 - p) * (1 - p)) * (1 - 2 * p + 2 * p * x - x * x), 2 * m / ((1 - p) * (1 - p)) * (p - x))
        case let .fiveDigit(number, designLift):
            guard let (r, k1) = fiveDigitLines[number] else { return (0, 0) }
            let k = k1 * designLift / 0.3
            if x < r { return (k / 6 * (x * x * x - 3 * r * x * x + r * r * (3 - r) * x), k / 6 * (3 * x * x - 6 * r * x + r * r * (3 - r))) }
            return (k * r * r * r / 6 * (1 - x), -k * r * r * r / 6)
        }
    }

    /// A closed outline of unit chord, cosine-spaced: the upper surface from the trailing edge to the leading edge,
    /// then the lower surface back, `points` in all.
    public static func section(_ line: MeanLine, thickness: Double, points: Int) -> [SIMD2<Double>] {
        let side = points / 2
        func surface(_ upper: Bool) -> [SIMD2<Double>] {
            (0...side).map { i in
                let x = (1 - cos(Double.pi * Double(i) / Double(side))) / 2
                let (height, slope) = meanLine(x, line)
                let theta = atan(slope)
                let t = halfThickness(x, thickness: thickness)
                return upper ? SIMD2(x - t * sin(theta), height + t * cos(theta)) : SIMD2(x + t * sin(theta), height - t * cos(theta))
            }
        }
        let upper = Array(surface(true).reversed())
        let lower = surface(false).dropFirst().dropLast()
        return upper + lower
    }
}
