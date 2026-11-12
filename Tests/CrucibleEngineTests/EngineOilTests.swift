import Foundation
import Testing

@testable import CrucibleEngine

/// Engine oil by SAE grade, its viscosity by Walther's equation, and the friction it sets.
@Suite struct EngineOilTests {
    private func oil(_ grade: String) -> EngineOil {
        guard let found = EngineOil.named(grade) else { preconditionFailure("no oil \(grade)") }
        return found
    }

    @Test func waltherPassesThroughBothPoints() {
        // Each grade at 40 °C and 100 °C is the kinematic viscosity it is given, mm²/s, and in between it falls steadily.
        for grade in EngineOil.grades {
            #expect(abs(grade.kinematic(at: 313.15) * 1e6 - grade.kinematic40 * 1e6) < 1e-9, "\(grade.grade)")
            #expect(abs(grade.kinematic(at: 373.15) * 1e6 - grade.kinematic100 * 1e6) < 1e-9, "\(grade.grade)")
            #expect(grade.kinematic(at: 333.15) < grade.kinematic40 && grade.kinematic(at: 333.15) > grade.kinematic100, "\(grade.grade)")
        }
        // Every hot viscosity sits in its SAE J300 class: 20 below 9.3 mm²/s, 30 to 12.5, 40 to 16.3, 50 to 21.9.
        for (grade, range) in [("0W-20", 6.9..<9.3), ("5W-30", 9.3..<12.5), ("5W-40", 12.5..<16.3), ("10W-40", 12.5..<16.3), ("15W-40", 12.5..<16.3), ("20W-50", 16.3..<21.9)] {
            #expect(range.contains(oil(grade).kinematic100 * 1e6), "\(grade)")
        }
    }

    @Test func atTheReferenceOilFrictionIsChenAndFlynns() {
        // 5W-30 at 90 °C, which the presets were fitted with: 0.4 + 0.005 · 60 + 0.09 · 10 + 0.0009 · 100 bar = 1.69 bar.
        let reference = EngineFriction.meanPressure(peakPressure: 60e5, meanPistonSpeed: 10, oil: oil("5W-30"), temperature: 363.15)
        #expect(abs(reference - 1.69e5) < 1e-6, "\(reference)")
    }

    @Test func thinnerOilRubsLess() {
        let rubbing = ["0W-20", "5W-30", "20W-50"].map { EngineFriction.meanPressure(peakPressure: 60e5, meanPistonSpeed: 10, oil: oil($0), temperature: 363.15) }
        #expect(rubbing[0] < rubbing[1] && rubbing[1] < rubbing[2], "\(rubbing)")
    }

    @Test func coldOilRubsMore() {
        // Sandoval and Heywood: cold, an engine rubs about twice what it does warm. 5W-30 by Walther: 155.5 mm²/s at 20 °C, 13.58 at
        // 90 °C, so the oil's share of the friction grows by √(μ₂₀/μ₉₀) = 3.464: (0.7 + 3.464 · 0.99) / 1.69 = 2.443 times in all.
        #expect(abs(oil("5W-30").kinematic(at: 293.15) * 1e6 - 155.50) < 0.01 && abs(oil("5W-30").kinematic(at: 363.15) * 1e6 - 13.580) < 0.001)
        let cold = EngineFriction.meanPressure(peakPressure: 60e5, meanPistonSpeed: 10, oil: oil("5W-30"), temperature: 293.15)
        let warm = EngineFriction.meanPressure(peakPressure: 60e5, meanPistonSpeed: 10, oil: oil("5W-30"), temperature: 363.15)
        #expect(abs(cold / warm - 2.443) < 0.001, "\(cold / warm)")
    }
}
