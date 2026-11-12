import Foundation
import Testing

@testable import CrucibleRocket

/// A solid motor: the chamber pressure where the gas the grain makes leaves through the throat, and the thrust curve that follows.
@Suite struct RocketSolidMotorTests {
    /// A propellant of 1800 kg/m³ burning at 5 mm/s at 1 MPa with an exponent of 0.3, its gas at 2000 K, 25 g/mol and γ 1.2.
    private let propellant = RocketSolidPropellant(
        name: "test", density: 1800, burnRate: [.init(from: 0, coefficient: 0.005 / pow(1e6, 0.3), exponent: 0.3)], temperature: 2000,
        molarMass: 0.025, gamma: 1.2, source: "a propellant for the tests")

    /// Three BATES segments of a 54 mm motor, a throat of 11.6 mm and an area ratio of 6, delivering 90 % of the ideal thrust.
    private var motor: RocketSolidMotor {
        RocketSolidMotor(
            grains: Array(repeating: RocketGrain(radius: 0.027, length: 0.09, port: .circle(radius: 0.01), burningEnds: 2), count: 3),
            propellant: propellant, throatDiameter: 0.0116, areaRatio: 6, efficiency: 0.9)
    }

    @Test func thePressureBalancesTheGasMadeAndLet() throws {
        // At every point what the grain burns, ρ r(p) A_b, leaves through the throat as p A_t / c*.
        let curve = try motor.fire(ambient: 1e5)
        let throat = Double.pi / 4 * 0.0116 * 0.0116, speed = propellant.characteristicVelocity
        #expect(curve.points.count > 50)
        for point in curve.points {
            let made = propellant.density * propellant.burnRate(at: point.pressure) * point.burningArea
            #expect(abs(made / (point.pressure * throat / speed) - 1) < 1e-6 && abs(point.massFlow - made) < 1e-9 * made, "\(point)")
        }
        #expect((3e6...8e6).contains(curve.peakPressure), "\(curve.peakPressure)")
    }

    @Test func theImpulseIsThePropellantTimesItsDeliveredExhaustSpeed() throws {
        // In vacuum the thrust coefficient is the area ratio's alone, so the impulse is η C_F c* times the propellant burnt: all of
        // three segments, 3 π (R² − r₀²) L of it.
        let curve = try motor.fire(ambient: 0)
        let mass = 1800 * 3 * Double.pi * (0.027 * 0.027 - 0.01 * 0.01) * 0.09
        let coefficient = RocketIdeal.thrustCoefficient(gamma: 1.2, pressureRatio: RocketIdeal.pressureRatio(gamma: 1.2, areaRatio: 6), ambientRatio: 0)
        #expect(abs(curve.propellantMass / mass - 1) < 1e-4, "\(curve.propellantMass) against \(mass)")
        #expect(abs(curve.totalImpulse / (0.9 * coefficient * propellant.characteristicVelocity * mass) - 1) < 1e-4, "\(curve.totalImpulse)")
        #expect(abs(curve.averageThrust * curve.burnTime - curve.totalImpulse) < 1e-9 * curve.totalImpulse && curve.impulseClass == "K", "\(curve.totalImpulse) N·s")
        // Into air at 1 bar the exit's six throats of area push against it for the whole burn: η ε p_a A_t t_b less.
        let low = try motor.fire(ambient: 1e5), throat = Double.pi / 4 * 0.0116 * 0.0116
        #expect(abs(curve.totalImpulse - low.totalImpulse - 0.9 * 6 * 1e5 * throat * curve.burnTime) < 1e-6 * curve.totalImpulse, "\(low.totalImpulse)")
    }

    @Test func aBurnRateFollowsTheRangeItsPressureIsIn() {
        // Below 3 MPa n 0.3, above it n 0.6 from the same rate at 3 MPa: each pressure takes its own range's law.
        let joined = 0.005 * pow(3.0, 0.3)
        let two = RocketSolidPropellant(
            name: "two", density: 1800,
            burnRate: [.init(from: 3e6, coefficient: joined / pow(3e6, 0.6), exponent: 0.6), .init(from: 0, coefficient: 0.005 / pow(1e6, 0.3), exponent: 0.3)],
            temperature: 2000, molarMass: 0.025, gamma: 1.2, source: "two ranges")
        #expect(abs(two.burnRate(at: 1e6) - 0.005) < 1e-12 && abs(two.burnRate(at: 6e6) - joined * pow(2.0, 0.6)) < 1e-12)
    }

    @Test func aMotorIsClassedByItsImpulse() {
        // Each letter doubles: A up to 2.5 N·s, B up to 5, … O up to 40 960; below A the halves.
        let classes = [0.5, 1.0, 2.4, 2.6, 50, 1000, 40_000].map(RocketSolidMotor.impulseClass)
        #expect(classes == ["1/4A", "1/2A", "A", "B", "F", "J", "O"], "\(classes)")
    }

    @Test func anAreaRatioOfOneIsTheThroat() {
        // The exit as wide as the throat expands the gas to the critical ratio, ((γ+1)/2)^(γ/(γ−1)); 6 takes it to 40.22 at γ 1.2. The
        // area ratio is flat at its least, so there the ratio is found only to the root of the rounding.
        #expect(abs(RocketIdeal.pressureRatio(gamma: 1.2, areaRatio: 1) / pow(2.2 / 2, 1.2 / 0.2) - 1) < 1e-7)
        #expect(abs(RocketIdeal.areaRatio(gamma: 1.2, pressureRatio: RocketIdeal.pressureRatio(gamma: 1.2, areaRatio: 6)) / 6 - 1) < 1e-9)
    }
}
