import Foundation
import Testing

@testable import CrucibleFlow

/// A cone in a supersonic stream by Taylor and Maccoll's solution, air, γ 1.4.
@Suite struct GasConeTests {
    private func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }
    private func degrees(_ radians: Double) -> Double { radians * 180 / .pi }

    @Test func aConeOfTenDegreesAtMachTwoIsTheTextbooks() throws {
        // Anderson's worked example (Modern Compressible Flow, ch. 10): the shock at 31.2°, where a wedge of 10° has it at 39.3°, and
        // the pressure on the cone 1.29 times the stream's. To more places: 31.206°, 1.2925, Mach 1.834 on the surface.
        let cone = try GasDynamics.cone(mach: 2, halfAngle: radians(10), gamma: 1.4)
        #expect(abs(degrees(cone.shockAngle) - 31.2061) < 1e-3 && abs(cone.surfacePressure - 1.292518) < 1e-5 && abs(cone.surfaceMach - 1.834028) < 1e-5, "\(cone)")
        // Blunter and faster: 20° at Mach 3 — 29.615°, 2.7909, Mach 2.290; 15° at Mach 5 — 20.028°, 3.6991.
        let twenty = try GasDynamics.cone(mach: 3, halfAngle: radians(20), gamma: 1.4), five = try GasDynamics.cone(mach: 5, halfAngle: radians(15), gamma: 1.4)
        #expect(abs(degrees(twenty.shockAngle) - 29.6146) < 1e-3 && abs(twenty.surfacePressure - 2.790900) < 1e-5 && abs(twenty.surfaceMach - 2.289954) < 1e-5)
        #expect(abs(degrees(five.shockAngle) - 20.0277) < 1e-3 && abs(five.surfacePressure - 3.699124) < 1e-5)
        // The cone's shock is weaker than the wedge's: the gas has a way round.
        let wedge = try GasDynamics.obliqueShock(mach: 2, deflection: radians(10), gamma: 1.4)
        #expect(cone.shockAngle < wedge.angle && cone.surfacePressure < wedge.jump.pressure)
    }

    @Test func aConeTooBluntLosesItsShock() throws {
        // The bluntest cone with its shock on: 40.69° at Mach 2, 49.34° at Mach 3, 30.56° at Mach 1.5; a wedge loses it at 22.97° already.
        for (mach, most) in [(2.0, 40.6885), (3.0, 49.3397), (1.5, 30.5608)] {
            #expect(abs(degrees(GasDynamics.largestCone(mach: mach, gamma: 1.4).halfAngle) - most) < 1e-3, "\(mach)")
        }
        _ = try GasDynamics.cone(mach: 2, halfAngle: radians(40), gamma: 1.4)
        #expect(throws: GasDynamics.Problem("at Mach 2 a shock stays on a cone of 40.69° at most: on one of 45° it stands off")) {
            try GasDynamics.cone(mach: 2, halfAngle: radians(45), gamma: 1.4)
        }
        #expect(throws: GasDynamics.Problem("a shock stands only in a stream faster than sound: Mach 1")) { try GasDynamics.cone(mach: 1, halfAngle: radians(5), gamma: 1.4) }
    }
}
