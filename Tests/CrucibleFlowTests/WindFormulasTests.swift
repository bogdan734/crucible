import Foundation
import Testing

@testable import CrucibleFlow

/// What moves the air, by the formulas: a propeller's or a fan's disk, a fan by its curve in a duct, a round jet, the wind over the
/// ground.
@Suite struct WindFormulasTests {
    @Test func aDiskInAStreamSpeedsTheAirByHalfItsWakesGain() {
        // Rankine and Froude's disk a metre across pushing 60 Pa on air of 1.2 kg/m³ that comes at 10 m/s: the air gains
        // −5 + √(25 + 60 / 2.4) = 2.0711 m/s by the disk and as much again behind it, where the stream is 0.8536 of the disk.
        let area = Double.pi * 0.25
        let disk = ActuatorDisk(thrust: 60 * area, area: area, density: 1.2, speed: 10)
        #expect(abs(disk.induced - 2.0710678118654755) < 1e-12 && abs(disk.through - 12.071067811865476) < 1e-12)
        #expect(abs(disk.wake - 14.142135623730951) < 1e-12 && abs(disk.pressureJump - 60) < 1e-12)
        #expect(abs(disk.power - 568.8356693811119) < 1e-9 && abs(disk.wakeArea - 0.670379265333622) < 1e-12)
        // Bernoulli either side of the disk: the jump is the wake's dynamic pressure less the stream's.
        #expect(abs(0.5 * 1.2 * (disk.wake * disk.wake - 100) - disk.pressureJump) < 1e-9)
    }

    @Test func aDiskInStillAirPullsTheAirThroughItself() {
        // The same disk hovering: √(T / 2ρA) = 5 m/s through it, 10 m/s in the wake of half its area, 235.6 W.
        let area = Double.pi * 0.25
        let disk = ActuatorDisk(thrust: 60 * area, area: area, density: 1.2, speed: 0)
        #expect(abs(disk.induced - 5) < 1e-12 && abs(disk.through - 5) < 1e-12 && abs(disk.wake - 10) < 1e-12)
        #expect(abs(disk.power - 235.61944901923448) < 1e-9 && abs(disk.wakeArea - area / 2) < 1e-12)
        // No thrust, no wind of its own.
        let idle = ActuatorDisk(thrust: 0, area: area, density: 1.2, speed: 7)
        #expect(idle.induced == 0 && idle.through == 7 && idle.wake == 7 && idle.wakeArea == area)
    }

    @Test func aFanSettlesWhereItsCurveMeetsTheDucts() throws {
        // A fan of 120 mm that gives 30 Pa shut off and 0.03 m³/s (108 m³/h) free, in a duct of its size that loses one dynamic
        // pressure, 0.6 (Q / A)²: 4690.8 Q² + 1000 Q − 30 = 0, Q = 0.026665 m³/s at 3.335 Pa; five dynamic pressures, 0.020318.
        let fan = try FanCurve.linear(freeFlow: 0.03, shutOff: 30), area = Double.pi * 0.06 * 0.06
        #expect(fan.points == [.init(flow: 0, pressure: 30), .init(flow: 0.03, pressure: 0)])
        let (half, shut, free) = (try fan.pressure(at: 0.015), try fan.pressure(at: 0), try fan.pressure(at: 0.03))
        #expect(abs(half - 15) < 1e-12 && abs(shut - 30) < 1e-12 && abs(free) < 1e-12)
        let open = try fan.operatingPoint(loss: 1, area: area, density: 1.2)
        #expect(abs(open.flow - 0.02666479212154099) < 1e-12 && abs(open.pressure - 3.335207878459009) < 1e-9, "\(open)")
        let tight = try fan.operatingPoint(loss: 5, area: area, density: 1.2)
        #expect(abs(tight.flow - 0.02031784770951895) < 1e-12 && abs(tight.pressure - 9.68215229048105) < 1e-9, "\(tight)")
        // A curve of three points is straight between them: (0, 40), (0.01, 35), (0.03, 0) gives 17.5 Pa at 0.02 m³/s.
        let passport = try FanCurve(points: [.init(flow: 0, pressure: 40), .init(flow: 0.01, pressure: 35), .init(flow: 0.03, pressure: 0)])
        let (late, early) = (try passport.pressure(at: 0.02), try passport.pressure(at: 0.005))
        #expect(abs(late - 17.5) < 1e-12 && abs(early - 37.5) < 1e-12)
        // No loss at all: the fan gives its free flow.
        let unhindered = try fan.operatingPoint(loss: 0, area: area, density: 1.2)
        #expect(abs(unhindered.flow - 0.03) < 1e-12 && unhindered.pressure == 0)
    }

    @Test func aCurveOutsideItsPointsIsRefused() throws {
        #expect(throws: FanCurve.Problem("a fan's curve needs two points or more, it has 1")) { try FanCurve(points: [.init(flow: 0, pressure: 30)]) }
        #expect(throws: FanCurve.Problem("a fan's curve needs rising flows, 0.02 m3/s comes after 0.02")) {
            try FanCurve(points: [.init(flow: 0, pressure: 30), .init(flow: 0.02, pressure: 10), .init(flow: 0.02, pressure: 0)])
        }
        #expect(throws: FanCurve.Problem("a fan's curve needs flows of 0 or more, it has -0.01 m3/s")) {
            try FanCurve(points: [.init(flow: -0.01, pressure: 30), .init(flow: 0.02, pressure: 0)])
        }
        #expect(throws: FanCurve.Problem("a fan needs a free flow and a shut-off pressure above 0")) { try FanCurve.linear(freeFlow: 0, shutOff: 30) }
        #expect(throws: FanCurve.Problem("a fan needs a free flow and a shut-off pressure above 0")) { try FanCurve.linear(freeFlow: 0.03, shutOff: 0) }
        let part = try FanCurve(points: [.init(flow: 0.01, pressure: 35), .init(flow: 0.02, pressure: 20)])
        #expect(throws: FanCurve.Problem("the fan's curve runs from 0.01 to 0.02 m3/s, not to 0.03")) { try part.pressure(at: 0.03) }
        #expect(throws: FanCurve.Problem("the fan's curve runs from 0.01 to 0.02 m3/s, not to 0.005")) { try part.pressure(at: 0.005) }
        // A duct that would hold the fan under the curve's first flow, and one that lets through more than its last.
        let area = Double.pi * 0.06 * 0.06
        #expect(throws: FanCurve.Problem("the duct holds the fan under 0.01 m3/s, where its curve starts")) { try part.operatingPoint(loss: 5000, area: area, density: 1.2) }
        #expect(throws: FanCurve.Problem("the duct lets the fan past 0.02 m3/s, where its curve ends")) { try part.operatingPoint(loss: 1, area: area, density: 1.2) }
    }

    @Test func aRoundJetSlowsAsTheDistanceGrows() {
        // Hussein, Capp and George's jet (1994, laser Doppler): the axis speed is 5.8 nozzles' speed over the distance in diameters,
        // the half-width 0.094 of the distance. A nozzle of 0.1 m at 20 m/s: 5.8 m/s on the axis and 0.188 m wide 2 m away.
        let jet = RoundJet(diameter: 0.1, speed: 20)
        #expect(RoundJet.decay == 5.8 && RoundJet.spread == 0.094)
        #expect(abs(jet.axisSpeed(at: 2) - 5.8) < 1e-12 && abs(jet.halfWidth(at: 2) - 0.188) < 1e-12)
        // Up to 5.8 diameters the axis still has the nozzle's speed, and the jet is no narrower than the nozzle.
        #expect(jet.axisSpeed(at: 0.2) == 20 && jet.axisSpeed(at: 0) == 20 && abs(jet.axisSpeed(at: 0.58) - 20) < 1e-12)
        #expect(jet.halfWidth(at: 0.1) == 0.05 && jet.halfWidth(at: 0) == 0.05)
    }

    @Test func theWindGrowsWithTheLogOfTheHeight() {
        // Richards and Hoxey's wind (1993) with Hargreaves and Wright's numbers (2007): 10 m/s at 6 m over grass of z₀ = 0.01 m.
        // u* = 10 · 0.4 / ln(6.01 / 0.01) = 0.62514 m/s; 13.596 m/s at 60 m; k = u*² / √0.09 = 1.3027 m²/s².
        let wind = WindProfile(speed: 10, height: 6, roughness: 0.01)
        #expect(WindProfile.kappa == 0.4 && WindProfile.cMu == 0.09)
        #expect(abs(wind.friction - 0.6251372435549492) < 1e-12 && abs(wind.speed(at: 6) - 10) < 1e-12 && wind.speed(at: 0) == 0)
        #expect(abs(wind.speed(at: 60) - 13.596237127052108) < 1e-12 && abs(wind.energy - 1.3026552442649328) < 1e-12)
        #expect(abs(wind.dissipation(at: 6) - 0.10162291705934015) < 1e-12)
    }
}
