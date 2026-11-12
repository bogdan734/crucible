import Foundation
import Testing

@testable import CrucibleRocket

/// The ideal rocket of constant γ, the yardstick the chamber and nozzle are held to.
@Suite struct RocketIdealTests {
    @Test func theNoteNumbersHold() {
        // The fuels note §3: 3500 K, 13.5 g/mol, γ 1.20, chamber over exit pressure 1000 → c* 2264 m/s, ε 71.6, C_F 1.929 in vacuum, 445 s.
        let speed = RocketIdeal.characteristicVelocity(temperature: 3500, molarMass: 0.0135, gamma: 1.2)
        let ratio = RocketIdeal.areaRatio(gamma: 1.2, pressureRatio: 1000)
        let coefficient = RocketIdeal.thrustCoefficient(gamma: 1.2, pressureRatio: 1000, ambientRatio: 0)
        let impulse = RocketIdeal.specificImpulse(characteristicVelocity: speed, thrustCoefficient: coefficient)
        #expect(abs(speed / 2264 - 1) < 1e-3 && abs(ratio / 71.6 - 1) < 1e-3, "\(speed) m/s, ε \(ratio)")
        #expect(abs(coefficient / 1.929 - 1) < 1e-3 && abs(impulse / 445 - 1) < 1e-3, "C_F \(coefficient), \(impulse) s")
    }

    @Test func theAirOutsideTakesBackWhatTheNozzleOverExpands() {
        // Expanded to the air's own pressure the pressure term is nought; into air above the exit pressure the nozzle loses the
        // difference over its whole exit.
        let matched = RocketIdeal.thrustCoefficient(gamma: 1.2, pressureRatio: 100, ambientRatio: 0.01)
        let momentum = RocketIdeal.thrustCoefficient(gamma: 1.2, pressureRatio: 100, ambientRatio: 0) - RocketIdeal.areaRatio(gamma: 1.2, pressureRatio: 100) / 100
        #expect(abs(matched - momentum) < 1e-12, "\(matched) against \(momentum)")
        let thick = RocketIdeal.thrustCoefficient(gamma: 1.2, pressureRatio: 100, ambientRatio: 0.02)
        #expect(abs(matched - thick - RocketIdeal.areaRatio(gamma: 1.2, pressureRatio: 100) * 0.01) < 1e-12)
    }

    @Test func tsiolkovskySaysWhatAMassRatioBuys() {
        // 3 km/s of exhaust and a tenth of the mass left: 3000 ln 10.
        #expect(abs(RocketIdeal.deltaV(exhaustVelocity: 3000, initialMass: 100, finalMass: 10) - 3000 * log(10.0)) < 1e-9)
    }
}
