import Foundation

/// A screw's tightening in closed form, VDI 2230 Part 1 (2015) as `docs/research/2026-11-12-s10-life-note.md` §3.3 gives it: the torque
/// to preload, how far the method scatters it, what settling takes, what the screw bears while it is twisted, its endurance. SI units.
public enum CADBoltRules {
    /// ISO 898-1 property classes: least ultimate and 0.2 % proof strength, Pa.
    public struct Grade: Equatable, Sendable {
        public let name: String
        public let ultimate: Double
        public let yield: Double
    }

    public static let grades = [Grade(name: "8.8", ultimate: 800e6, yield: 640e6), Grade(name: "10.9", ultimate: 1040e6, yield: 940e6), Grade(name: "12.9", ultimate: 1220e6, yield: 1100e6)]

    public static func grade(_ name: String) -> Grade? { grades.first { $0.name == name } }

    /// How a screw is tightened, and α_A = F_Mmax / F_Mmin for it: a torque wrench 1.6, angle- or yield-controlled 1.3, an impact
    /// wrench or the hand 3.
    public enum Method: String, CaseIterable, Sendable {
        case torque, angle, impact

        public var scatter: Double {
            switch self {
            case .torque: 1.6
            case .angle: 1.3
            case .impact: 3.0
            }
        }
    }

    /// ISO 261 coarse pitch of a metric thread, m; nil for a diameter that is not a standard one.
    public static func coarsePitch(diameter: Double) -> Double? {
        let pitches: [Double: Double] = [3: 0.5, 4: 0.7, 5: 0.8, 6: 1.0, 8: 1.25, 10: 1.5, 12: 1.75, 14: 2.0, 16: 2.0, 20: 2.5, 24: 3.0, 30: 3.5]
        return pitches[(diameter * 1000).rounded()].flatMap { abs(diameter * 1000 - (diameter * 1000).rounded()) < 1e-9 ? $0 / 1000 : nil }
    }

    /// The pitch diameter d2 and the minor diameter d3 of an ISO metric thread.
    private static func diameters(_ diameter: Double, _ pitch: Double) -> (pitch: Double, minor: Double) {
        (diameter - 0.6495 * pitch, diameter - 1.2269 * pitch)
    }

    /// m²: π/4 ((d2 + d3)/2)².
    public static func stressArea(diameter: Double, pitch: Double) -> Double {
        let (d2, d3) = diameters(diameter, pitch)
        return .pi / 4 * pow((d2 + d3) / 2, 2)
    }

    /// The mean diameter a socket head bears on, m: 1.375 d, between its head of about 1.6 d and its clearance hole of about 1.1 d.
    public static func bearingDiameter(diameter: Double) -> Double { 1.375 * diameter }

    /// N of preload that `torque` (N·m) gives: M_A = F (0.16 P + 0.58 d2 μ_G + D_Km/2 μ_K).
    public static func preload(torque: Double, diameter: Double, pitch: Double, threadFriction: Double, headFriction: Double, bearingDiameter: Double) -> Double {
        let (d2, _) = diameters(diameter, pitch)
        return torque / (0.16 * pitch + 0.58 * d2 * threadFriction + bearingDiameter / 2 * headFriction)
    }

    /// N the screw may be tightened to, its tension and the thread's twist together under 0.9 R_p0.2:
    /// 0.9 R_p0.2 A_s / √(1 + 3 [1.5 (d2/ds)(P/(π d2) + 1.155 μ_G)]²), ds = (d2 + d3)/2.
    public static func assemblyLimit(diameter: Double, pitch: Double, yield: Double, threadFriction: Double) -> Double {
        let (d2, d3) = diameters(diameter, pitch)
        let twist = 1.5 * d2 / ((d2 + d3) / 2) * (pitch / (.pi * d2) + 1.155 * threadFriction)
        return 0.9 * yield * stressArea(diameter: diameter, pitch: pitch) / (1 + 3 * twist * twist).squareRoot()
    }

    /// σ_ASV, Pa: the stress amplitude a thread rolled before heat treatment endures, 0.85 (150/d + 45) MPa with d in mm.
    public static func fatigueStrength(diameter: Double) -> Double { 0.85 * (150 / (diameter * 1000) + 45) * 1e6 }

    /// N of preload the joint loses as its interfaces settle by `settling` (m) over its resilience (m/N).
    public static func embeddingLoss(settling: Double, resilience: Double) -> Double { settling / resilience }
}
