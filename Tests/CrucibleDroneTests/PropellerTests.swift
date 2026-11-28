import Foundation
import Testing

@testable import CrucibleDrone

/// A propeller by blade element and momentum theory, against what the theory must keep whatever the propeller.
@Suite struct PropellerTests {
    /// APC's 10×4.7 Slow Flyer as the UIUC database measured its blade.
    private static let tenByFour = """
        r/R    c/R     beta
        0.15   0.109   21.11
        0.20   0.132   23.90
        0.25   0.156   24.65
        0.30   0.176   24.11
        0.35   0.193   22.78
        0.40   0.206   21.01
        0.45   0.216   19.00
        0.50   0.223   17.06
        0.55   0.226   15.33
        0.60   0.225   13.82
        0.65   0.219   12.51
        0.70   0.210   11.36
        0.75   0.197   10.27
        0.80   0.179   9.32
        0.85   0.157   8.36
        0.90   0.130   7.27
        0.95   0.087   6.15
        1.00   0.042   5.04
        """

    private func propeller(_ airfoil: Airfoil = .apcSlowFlyer) throws -> Propeller {
        try Propeller(uiuc: Self.tenByFour, diameter: 0.254, airfoil: airfoil)
    }

    @Test func aBladeIsReadFromTheDatabasesLines() throws {
        let read = try propeller()
        #expect(read.stations.count == 18 && read.blades == 2 && read.diameter == 0.254 && read.elements == 40)
        #expect(read.stations[0] == Propeller.Station(radius: 0.15, chord: 0.109, pitch: 21.11 * .pi / 180) && read.stations[17].radius == 1)
        // Between stations, straight; before the first and past the last, the end ones.
        let between = read.section(0.725)
        #expect(abs(between.chord - 0.2035) < 1e-12 && abs(between.pitch - 10.815 * .pi / 180) < 1e-12)
        #expect(read.section(0.1) == Propeller.Station(radius: 0.15, chord: 0.109, pitch: 21.11 * .pi / 180) && read.section(1).chord == 0.042)
        // A blade of one station, one going inwards, one that stops short of its tip, and a propeller of no blades are refused.
        let refusal = "a blade is two stations or more outwards to the tip at r/R 1, each with a chord above nought"
        for text in ["1.0 0.1 5", "0.5 0.1 5\n0.4 0.1 5\n1.0 0.1 5", "0.2 0.1 5\n0.9 0.1 5", "0.2 0 5\n1.0 0.1 5"] {
            #expect(throws: Propeller.Problem(refusal)) { try Propeller(uiuc: text, diameter: 0.25, airfoil: .qpropExample) }
        }
        #expect(throws: Propeller.Problem("a propeller has a diameter above nought and a blade or more, not 0.25 m and 0")) {
            try Propeller(uiuc: Self.tenByFour, diameter: 0.25, blades: 0, airfoil: .qpropExample)
        }
    }

    @Test func aSectionLiftsAndDragsAsQPROPsModelSays() {
        let section = Airfoil.qpropExample
        // At nought angle and the reference Reynolds number: its lift, and its least drag there.
        let level = section.coefficients(alpha: 0, reynolds: 70000, mach: 0)
        #expect(level.lift == 0.5 && abs(level.drag - 0.028) < 1e-15)
        // 0.1 rad up: 1.08 of lift, the drag rising above the lift of least drag; 0.1 rad down, below it.
        let up = section.coefficients(alpha: 0.1, reynolds: 70000, mach: 0), down = section.coefficients(alpha: -0.1, reynolds: 70000, mach: 0)
        #expect(abs(up.lift - 1.08) < 1e-12 && abs(up.drag - (0.028 + 0.05 * 0.58 * 0.58)) < 1e-12)
        #expect(abs(down.lift + 0.08) < 1e-12 && abs(down.drag - (0.028 + 0.02 * 0.58 * 0.58)) < 1e-12)
        // Past its limits it is held there and stalls: drag grows by 2 sin² of the angle past the angle of least drag.
        let stalled = section.coefficients(alpha: 0.3, reynolds: 70000, mach: 0)
        #expect(stalled.lift == 1.2 && abs(stalled.drag - (0.028 + 0.05 * 0.49 + 2 * pow(sin(0.3), 2))) < 1e-12)
        #expect(section.coefficients(alpha: -0.5, reynolds: 70000, mach: 0).lift == -0.3)
        // A quarter of the Reynolds number: drag up by 4^0.7; the lift as it was, this section's lift exponent being nought.
        let slow = section.coefficients(alpha: 0, reynolds: 17500, mach: 0)
        #expect(slow.lift == 0.5 && abs(slow.drag - 0.028 * pow(4, 0.7)) < 1e-12)
        // Mach 0.6: lift over √(1 − 0.36) = 0.8.
        #expect(abs(section.coefficients(alpha: 0, reynolds: 70000, mach: 0.6).lift - 0.625) < 1e-12)
        // The Slow Flyer's lift follows the Reynolds number: a quarter of it, 4^−0.2 of the lift. Its stall is measured from its
        // angle of least drag, (0.5 − 0.7) / 5.8 rad: at 0.15 rad, 1.2 of lift, held.
        let flyer = Airfoil.apcSlowFlyer
        #expect(abs(flyer.coefficients(alpha: 0, reynolds: 17500, mach: 0).lift - 0.7 * pow(0.25, 0.2)) < 1e-12)
        let over = flyer.coefficients(alpha: 0.15, reynolds: 70000, mach: 0)
        #expect(over.lift == 1.2 && abs(over.drag - (0.022 + 0.05 * 0.49 + 2 * pow(sin(0.15 + 0.2 / 5.8), 2))) < 1e-12)
        // Below a Reynolds number of 1000 the section is taken as at 1000.
        #expect(section.coefficients(alpha: 0, reynolds: 10, mach: 0) == section.coefficients(alpha: 0, reynolds: 1000, mach: 0))
        #expect(abs(section.noLift + 0.5 / 5.8) < 1e-15)
    }

    @Test func coefficientsDoNotChangeWithSpeedWhenNothingDependsOnIt() throws {
        // With drag and lift that do not follow the Reynolds number and air too stiff for Mach to matter, a propeller at the same
        // advance ratio has the same coefficients at any speed: four times the thrust and eight times the power at twice the rpm.
        var section = Airfoil.apcSlowFlyer
        (section.dragExponent, section.liftExponent) = (0, 0)
        let blade = try propeller(section)
        var air = Propeller.Air()
        air.soundSpeed = 1e9
        let (slow, fast) = (blade.performance(rpm: 3000, speed: 5, air: air), blade.performance(rpm: 6000, speed: 10, air: air))
        #expect(abs(fast.thrustCoefficient / slow.thrustCoefficient - 1) < 1e-9 && abs(fast.powerCoefficient / slow.powerCoefficient - 1) < 1e-9)
        #expect(abs(fast.thrust / slow.thrust - 4) < 1e-8 && abs(fast.power / slow.power - 8) < 1e-8 && abs(fast.advance - slow.advance) < 1e-15)
        // The same propeller in air half as dense: half the thrust.
        var thin = air
        thin.density /= 2
        #expect(abs(blade.performance(rpm: 3000, speed: 5, air: thin).thrust / slow.thrust - 0.5) < 1e-9)
    }

    @Test func aHoveringPropellerIsLessThanAPerfectDisk() throws {
        // In still air at 5000 rpm the 10×4.7 pushes 4.3 N for 37 W. Momentum theory's perfect disk would need only T^1.5 / √(2ρA)
        // for that thrust: the figure of merit, its share of the power, is below one and above a half, as for small propellers.
        let blade = try propeller(), still = blade.performance(rpm: 5000, speed: 0)
        let area = Double.pi * 0.127 * 0.127, ideal = pow(still.thrust, 1.5) / (2 * 1.225 * area).squareRoot()
        #expect(abs(still.thrust / 4.2957 - 1) < 1e-3 && abs(still.power / 37.463 - 1) < 1e-3, "\(still)")
        #expect(ideal / still.power > 0.5 && ideal / still.power < 0.75, "\(ideal / still.power)")
        #expect(still.advance == 0 && still.efficiency == 0 && abs(still.power - still.torque * 5000 * .pi / 30) < 1e-9)
        // In a stream, it pushes less and turns some of the power into the stream's work: J CT / CP.
        let flying = blade.performance(rpm: 5000, speed: 8)
        #expect(abs(flying.advance - 8 / (5000.0 / 60 * 0.254)) < 1e-12)
        #expect(flying.thrust < still.thrust && flying.efficiency > 0.3 && abs(flying.efficiency - flying.advance * flying.thrustCoefficient / flying.powerCoefficient) < 1e-12)
        // Faster than its pitch carries it, the blades hold the stream back: the thrust turns over, and with it the efficiency
        // has no meaning and is told as nought.
        let windmill = blade.performance(rpm: 5000, speed: 30)
        #expect(windmill.thrust < 0 && windmill.efficiency == 0, "\(windmill)")
        // Far faster, no element can balance its thrust: each is taken at the angle at which it lifts nothing, and only drags.
        #expect(blade.performance(rpm: 5000, speed: 100).thrust < 0)
        // Where sound is slow, the sections meet the air at higher Mach numbers and lift more for their angle.
        var slow = Propeller.Air()
        slow.soundSpeed = 90
        let loud = blade.performance(rpm: 5000, speed: 8, air: slow)
        #expect(abs(loud.thrust / 2.6131 - 1) < 1e-3 && abs(flying.thrust / 2.3620 - 1) < 1e-3, "\(loud.thrust) \(flying.thrust)")
    }

    @Test func finerElementsChangeLittle() throws {
        // Forty elements to a blade are within half a percent of a hundred and sixty, in still air and in a stream.
        var fine = try propeller()
        fine.elements = 160
        let coarse = try propeller()
        for speed in [0.0, 8] {
            let (a, b) = (coarse.performance(rpm: 5000, speed: speed), fine.performance(rpm: 5000, speed: speed))
            #expect(abs(a.thrust / b.thrust - 1) < 0.005 && abs(a.power / b.power - 1) < 0.005, "\(speed): \(a.thrust) \(b.thrust)")
        }
        // Prandtl's factor is one far from the tip and the hub and falls to nought at them.
        let blade = try propeller()
        #expect(abs(blade.prandtl(0.06, 0.127, 0.019, 0.2) - 1) < 0.01 && blade.prandtl(0.1269, 0.127, 0.019, 0.2) < 0.1 && blade.prandtl(0.127, 0.127, 0.019, 0.2) == 1e-4)
        #expect(blade.prandtl(0.0191, 0.127, 0.019, 0.2) < 0.2 && blade.prandtl(0.06, 0.127, 0.019, 0.2) > blade.prandtl(0.11, 0.127, 0.019, 0.2))
    }
}
