import Foundation
import Testing

@testable import CrucibleFlow

/// A perfect gas in steady flow, against the tables of NACA Report 1135 for air, γ 1.4.
@Suite struct GasDynamicsTests {
    private let gamma = 1.4

    private func degrees(_ radians: Double) -> Double { radians * 180 / .pi }
    private func radians(_ degrees: Double) -> Double { degrees * .pi / 180 }

    @Test func aStreamAtMachTwoHasTheTablesRatios() throws {
        // M 2: T/T0 0.5556, p/p0 0.1278, ρ/ρ0 0.2300, A/A* 1.6875; at rest all are 1 and the tube is endless.
        let stopped = GasDynamics.stagnation(mach: 2, gamma: gamma)
        #expect(abs(1 / stopped.temperature - 0.555556) < 1e-6 && abs(1 / stopped.pressure - 0.127805) < 1e-6 && abs(1 / stopped.density - 0.230048) < 1e-6)
        #expect(abs(GasDynamics.areaRatio(mach: 2, gamma: gamma) - 1.6875) < 1e-12 && GasDynamics.areaRatio(mach: 1, gamma: gamma) == 1)
        let still = GasDynamics.stagnation(mach: 0, gamma: gamma)
        #expect(still.temperature == 1 && still.pressure == 1 && still.density == 1 && GasDynamics.areaRatio(mach: 0, gamma: gamma) == .infinity)
        // A tube twice its throat: M 2.197 beyond it, 0.3059 before it; a tube narrower than its throat is none.
        #expect(abs(try GasDynamics.mach(areaRatio: 2, gamma: gamma, supersonic: true) - 2.197198) < 1e-6)
        #expect(abs(try GasDynamics.mach(areaRatio: 2, gamma: gamma, supersonic: false) - 0.305904) < 1e-6)
        // At the throat itself the area is level, so the Mach number there is found to the root of the arithmetic's grain.
        #expect(abs(try GasDynamics.mach(areaRatio: 1, gamma: gamma, supersonic: true) - 1) < 1e-7)
        #expect(throws: GasDynamics.Problem("a stream tube is nowhere narrower than its throat: the area ratio 0.9 is under 1")) {
            try GasDynamics.mach(areaRatio: 0.9, gamma: gamma, supersonic: true)
        }
        // Helium, γ 5/3, at M 2: p/p0 = (1 + ⅓ · 4)^(−2.5) = 0.1202.
        #expect(abs(1 / GasDynamics.stagnation(mach: 2, gamma: 5.0 / 3).pressure - pow(7.0 / 3, -2.5)) < 1e-12)
    }

    @Test func aNormalShockIsTheTables() throws {
        // M 2: behind it M 0.5774, the pressure 4.5 times, the density 2.667, the temperature 1.6875, the total pressure 0.7209 of
        // what it was; M 3: 0.4752, 10.333, 3.857, 2.679, 0.3283. At M 1 nothing changes; below it there is no shock.
        let two = try GasDynamics.normalShock(mach: 2, gamma: gamma), three = try GasDynamics.normalShock(mach: 3, gamma: gamma)
        #expect(abs(two.machAfter - 0.577350) < 1e-6 && abs(two.pressure - 4.5) < 1e-12 && abs(two.density - 8.0 / 3) < 1e-12)
        #expect(abs(two.temperature - 1.6875) < 1e-12 && abs(two.totalPressure - 0.720874) < 1e-6)
        #expect(abs(three.machAfter - 0.475191) < 1e-6 && abs(three.pressure - 31.0 / 3) < 1e-12 && abs(three.density - 27.0 / 7) < 1e-12)
        #expect(abs(three.temperature - 2.679012) < 1e-6 && abs(three.totalPressure - 0.328344) < 1e-6)
        let sonic = try GasDynamics.normalShock(mach: 1, gamma: gamma)
        #expect(sonic.machAfter == 1 && sonic.pressure == 1 && sonic.density == 1 && abs(sonic.totalPressure - 1) < 1e-12)
        #expect(throws: GasDynamics.Problem("a shock stands only in a stream faster than sound: Mach 0.8")) { try GasDynamics.normalShock(mach: 0.8, gamma: gamma) }
    }

    @Test func aWedgeTurnsTheStreamThroughAnObliqueShock() throws {
        // M 2 turned 10°: the weak shock at 39.31°, the pressure 1.707 times, M 1.641 behind; the strong one at 83.70°. M 3 turned 20°:
        // 37.76°, 3.771, 1.994.
        let ten = try GasDynamics.obliqueShock(mach: 2, deflection: radians(10), gamma: gamma)
        #expect(abs(degrees(ten.angle) - 39.3139) < 1e-3 && abs(ten.jump.pressure - 1.706579) < 1e-5 && abs(ten.jump.machAfter - 1.640522) < 1e-5, "\(ten)")
        let strong = try GasDynamics.obliqueShock(mach: 2, deflection: radians(10), gamma: gamma, strong: true)
        #expect(abs(degrees(strong.angle) - 83.7001) < 1e-3 && strong.jump.machAfter < 1 && strong.jump.pressure > 4.4)
        let twenty = try GasDynamics.obliqueShock(mach: 3, deflection: radians(20), gamma: gamma)
        #expect(abs(degrees(twenty.angle) - 37.7636) < 1e-3 && abs(twenty.jump.pressure - 3.771257) < 1e-5 && abs(twenty.jump.machAfter - 1.994132) < 1e-5)
        // The turn a shock at an angle gives is the θ-β-M relation's: back from the angle found.
        #expect(abs(GasDynamics.deflection(mach: 2, shockAngle: ten.angle, gamma: gamma) - radians(10)) < 1e-12)
        // A Mach wave turns nothing, a normal shock nothing either.
        #expect(abs(GasDynamics.deflection(mach: 2, shockAngle: asin(0.5), gamma: gamma)) < 1e-12 && abs(GasDynamics.deflection(mach: 2, shockAngle: .pi / 2, gamma: gamma)) < 1e-12)
        // No turn at all: the weak shock is a Mach wave and changes nothing.
        let none = try GasDynamics.obliqueShock(mach: 2, deflection: 0, gamma: gamma)
        #expect(abs(none.angle - asin(0.5)) < 1e-9 && abs(none.jump.pressure - 1) < 1e-9 && abs(none.jump.machAfter - 2) < 1e-8)
    }

    @Test func aTurnTooSharpDetachesTheShock() throws {
        // At M 2 an attached shock turns the stream 22.97° at most, standing at 64.67°; at M 3 34.07° at 65.24°. Past that it stands off.
        let two = GasDynamics.largestDeflection(mach: 2, gamma: gamma), three = GasDynamics.largestDeflection(mach: 3, gamma: gamma)
        #expect(abs(degrees(two.deflection) - 22.9735) < 1e-3 && abs(degrees(two.shockAngle) - 64.6690) < 1e-3, "\(two)")
        #expect(abs(degrees(three.deflection) - 34.0734) < 1e-3 && abs(degrees(three.shockAngle) - 65.2408) < 1e-3, "\(three)")
        _ = try GasDynamics.obliqueShock(mach: 2, deflection: radians(22.9), gamma: gamma)
        #expect(throws: GasDynamics.Problem("at Mach 2 a shock turns the stream 22.97° at most: at 25° it stands off the body")) {
            try GasDynamics.obliqueShock(mach: 2, deflection: radians(25), gamma: gamma)
        }
        #expect(throws: GasDynamics.Problem("a shock stands only in a stream faster than sound: Mach 0.9")) {
            try GasDynamics.obliqueShock(mach: 0.9, deflection: radians(5), gamma: gamma)
        }
    }

    @Test func aCornerTurnedAwayFromIsAPrandtlMeyerFan() throws {
        // The angle the stream has turned in speeding from M 1: 26.380° at M 2, 49.757° at M 3, none at M 1; and back.
        #expect(abs(degrees(GasDynamics.prandtlMeyer(mach: 2, gamma: gamma)) - 26.3798) < 1e-4 && abs(degrees(GasDynamics.prandtlMeyer(mach: 3, gamma: gamma)) - 49.7573) < 1e-4)
        #expect(GasDynamics.prandtlMeyer(mach: 1, gamma: gamma) == 0)
        #expect(abs(try GasDynamics.mach(prandtlMeyer: radians(26.379761), gamma: gamma) - 2) < 1e-6)
        // Air cannot turn more than (√6 − 1) · 90° = 130.45°: past that it would be faster than any speed.
        #expect(throws: GasDynamics.Problem("the gas turns 130.45° at most in a fan: 135° is past the vacuum")) { try GasDynamics.mach(prandtlMeyer: radians(135), gamma: gamma) }
    }
}
