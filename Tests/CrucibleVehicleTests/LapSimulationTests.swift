import CrucibleWorld
import Foundation
import Testing

@testable import CrucibleVehicle

/// A car round a track as a point mass: what its grip, engine and brakes let it do on stretches of straight, bend and slope, against the
/// closed forms those cases have.
@Suite struct LapSimulationTests {
    private let gravity = 9.80665

    /// A 1000 kg car whose engine pushes with `force` N at every speed (one gear, torque flat, 0.2905 m wheels), brakes of `brake` N·m a wheel.
    private func car(
        force: Double, friction: Double = 3, drive: VehicleSpec.Drive = .rear, frontShare: Double = 0.5, height: Double = 0.5, drag: Double = 0,
        rolling: Double = 0, brake: Double = 5000
    ) -> VehicleSpec {
        let tire = VehicleSpec.Tire(width: 200, aspect: 50, rim: 15, loadIndex: 90, friction: friction, rollingResistance: rolling)
        return VehicleSpec(
            name: "test car", mass: 1000, frontShare: frontShare, centreHeight: height, wheelbase: 2.8, frontTrack: 1.5, rearTrack: 1.5,
            torque: [[500, force * tire.radius], [20_000, force * tire.radius]], maxRPM: 20_000, gears: [1], finalDrive: 1, shiftUp: 19_000,
            shiftDown: 1000, drive: drive, tire: tire, frontBrake: brake, rearBrake: brake, dragCoefficient: drag, frontalArea: drag > 0 ? 2 : 0,
            sources: ["a test car"])
    }

    /// Stretches of `length` m, the first `counts[0]` bending `bends[0]`, the next `counts[1]` bending `bends[1]` and so on.
    private func track(_ counts: [Int], bends: [Double], length: Double = 1, gradient: Double = 0, altitude: Double = 0, closed: Bool = false) throws -> LapTrack {
        let curvatures = zip(counts, bends).flatMap { Array(repeating: $1, count: $0) }, total = curvatures.count
        return try LapTrack(
            lengths: Array(repeating: length, count: total), curvatures: curvatures, gradients: Array(repeating: gradient, count: total),
            altitudes: Array(repeating: altitude, count: total), isClosed: closed)
    }

    /// The square of the speed after `distance` m by Runge–Kutta, `rate` being what the square of the speed gains in a metre at that square.
    private func integrate(from square: Double, over distance: Double, rate: (Double) -> Double) -> Double {
        let (steps, h) = (20_000, distance / 20_000)
        var w = square
        for _ in 0..<steps {
            let (k1, k2) = (rate(w), rate(w + h / 2 * rate(w)))
            let k3 = rate(w + h / 2 * k2), k4 = rate(w + h * k3)
            w += h / 6 * (k1 + 2 * k2 + 2 * k3 + k4)
        }
        return w
    }

    @Test func aStandingStartTakesTheTimeItsForceGives() throws {
        // 5000 N on 1000 kg, nothing in the way: 5 m/s², 200 m in √(2 · 200 / 5) = 8.944 s.
        let lap = try LapSimulation(car(force: 5000), efficiency: 1).run(try track([200], bends: [0]))
        #expect(abs(lap.time / (2 * 200.0 / 5).squareRoot() - 1) < 1e-9 && lap.distance == 200, "\(lap.time) s")
        #expect(abs(lap.speeds[200] - (2 * 5 * 200.0).squareRoot()) < 1e-6, "\(lap.speeds[200]) m/s")
    }

    @Test func theDrivenAxlesGripLimitsTheStart() throws {
        // A push that no grip could hold, on tyres of grip 1 and 60 % of the weight on the front axle: the rear axle bears its 40 % and what
        // the push shifts to it, a = μ g (1 − front share) / (1 − μ h / L) = 4.775 m/s²; the front axle bears its 60 % less what the push
        // takes off it, μ g share / (1 + μ h / L) = 4.992. On a slope of 0.2 the climb itself takes load off the front axle and puts it on
        // the rear: (F − R) / m with F = μ (W share ∓ R h / L) / (1 ∓ μ h / L), W the weight across the slope and R the pull of the slope:
        // 2.341 and 3.264 m/s².
        for (gradient, expected) in [(0.0, (rear: 4.775_412, front: 4.992_476)), (0.2, (rear: 2.341_338, front: 3.263_684))] {
            let ground = try track([10], bends: [0], gradient: gradient)
            for (drive, want) in [(VehicleSpec.Drive.rear, expected.rear), (.front, expected.front)] {
                let lap = try LapSimulation(car(force: 50_000, friction: 1, drive: drive, frontShare: 0.6), efficiency: 1).run(ground)
                let reached = lap.speeds[1] * lap.speeds[1] / 2
                #expect(abs(reached / want - 1) < 1e-4, "gradient \(gradient), \(drive): \(reached) m/s² against \(want)")
            }
        }
    }

    @Test func aBendCapsTheSpeedAtWhatTheGripHolds() throws {
        // Round a circle of 50 m radius the tyres (grip 1) hold v² / R = g: 22.14 m/s, and 2π R / v = 14.19 s a lap; on gravel, where the
        // grip is 0.55 of asphalt's 0.7, √(0.55 / 0.7) of that speed.
        let circle = try track([100], bends: [0.02], length: 2 * .pi * 50 / 100, closed: true)
        let (asphalt, gravel) = (
            try LapSimulation(car(force: 20_000, friction: 1), efficiency: 1).run(circle),
            try LapSimulation(car(force: 20_000, friction: 1), on: .gravel, efficiency: 1).run(circle)
        )
        let cap = (gravity * 50).squareRoot()
        #expect(asphalt.speeds.allSatisfy { abs($0 / cap - 1) < 1e-5 } && abs(asphalt.time / (2 * .pi * 50 / cap) - 1) < 1e-5, "\(asphalt.time) s")
        #expect(gravel.speeds.allSatisfy { abs($0 / cap / (0.55 / 0.7).squareRoot() - 1) < 1e-5 }, "\(gravel.speeds[0]) m/s")
    }

    @Test func aCarBrakesIntoABendAtItsGripsPace() throws {
        // 600 m of straight and 20 m of a bend of 30 m radius (17.15 m/s) on tyres of grip 1: the car pulls at the 5.97 m/s² of the rear
        // axle's grip and brakes at g, so a hundred metres before the bend it has the speed √(v² + 2 g 100); the peak where the two
        // curves meet, 382 m along, is 67.6 m/s.
        let ground = try track([600, 20], bends: [0, 1.0 / 30])
        let lap = try LapSimulation(car(force: 8000, friction: 1), efficiency: 1).run(ground)
        let bend = (gravity * 30).squareRoot()
        #expect(abs(lap.speeds[600] / bend - 1) < 1e-9, "\(lap.speeds[600]) m/s at the bend")
        #expect(abs(lap.speeds[500] / (bend * bend + 2 * gravity * 100).squareRoot() - 1) < 1e-9, "\(lap.speeds[500]) m/s a hundred metres before")
        #expect(abs((lap.speeds.max() ?? 0) / 67.56 - 1) < 0.01, "peak \(lap.speeds.max() ?? 0) m/s")
    }

    @Test func aBendOnASlopeHoldsLessSpeedAsTheGripPressesLess() throws {
        // On a slope of 0.2 the tyres are pressed by the weight across it, cos θ = 0.9806 of it: 600 m of straight and then 20 m of a bend of
        // 30 m radius, taken at √(μ g cos θ R) = 16.985 m/s instead of 17.15.
        let lap = try LapSimulation(car(force: 8000, friction: 1), efficiency: 1).run(try track([600, 20], bends: [0, 1.0 / 30], gradient: 0.2))
        #expect(abs(lap.speeds[600] - 16.984_886) < 1e-5, "\(lap.speeds[600]) m/s")
    }

    @Test func theCarBrakesAsItsStopsSayAndCornersAsItsBendsHold() throws {
        // Tyres that hold 0.8 g in a bend but stop the car at 1.3 g: 100 m before a bend of 30 m radius (15.34 m/s) the speed is
        // √(v² + 2 · 1.3 g · 100); on gravel, where grip is 0.55 / 0.7 of that, all of it scaled so; and in a bend the brakes have their g
        // times what the bend leaves of the grip, √(1 − (v² k / (0.8 g))²): the speed 20 and 30 m before the tight bend, after 400 m of
        // a bend of 100 m radius, is the square's integral back from the tight bend's 12.5 m/s.
        let spec = car(force: 8000, friction: 0.8)
        for (surface, scale) in [(WorldSurface.asphalt, 1.0), (.gravel, 0.55 / 0.7)] {
            let lap = try LapSimulation(spec, on: surface, efficiency: 1, braking: 1.3).run(try track([600, 20], bends: [0, 1.0 / 30]))
            let bend = (0.8 * scale * gravity * 30).squareRoot()
            #expect(abs(lap.speeds[500] / (bend * bend + 2 * 1.3 * scale * gravity * 100).squareRoot() - 1) < 1e-9, "\(surface): \(lap.speeds[500]) m/s")
        }
        let lap = try LapSimulation(spec, efficiency: 1, braking: 1.3).run(try track([80, 4], bends: [0.01, 0.05], length: 5))
        let tight = (0.8 * gravity * 20).squareRoot()
        for back in [20, 30] {
            let before = integrate(from: tight * tight, over: Double(back)) { 2 * self.gravity * 1.3 * max(1 - pow($0 * 0.01 / (0.8 * self.gravity), 2), 0).squareRoot() }.squareRoot()
            #expect(abs(lap.speeds[80 - back / 5] / before - 1) < 0.003, "\(lap.speeds[80 - back / 5]) m/s \(back) m before, against \(before)")
        }
    }

    @Test func theBrakesThemselvesCanLimitTheBraking() throws {
        // Brakes of 200 N·m a wheel, 4 · 200 / 0.2905 = 2754 N on 1000 kg, hold the car to 2.754 m/s² though the tyres could give g.
        let weak = car(force: 8000, friction: 1, brake: 200)
        let lap = try LapSimulation(weak, efficiency: 1).run(try track([600, 20], bends: [0, 1.0 / 30]))
        let (bend, pull) = ((gravity * 30).squareRoot(), 4 * 200 / weak.tire.radius / 1000)
        #expect(abs(lap.speeds[500] / (bend * bend + 2 * pull * 100).squareRoot() - 1) < 1e-9, "\(lap.speeds[500]) m/s")
    }

    @Test func brakingInABendLeavesLessGripForTheBrakes() throws {
        // 400 m of a bend of 100 m radius (31.3 m/s) into one of 20 m (14.0 m/s): the tyres' grip is shared, a_x = g √(μ² − (v² k / g)²), so
        // the car slows by a part of g only; the speed 20 and 30 m before the tight bend is that of the speed's square integrated back from 14.0 m/s.
        let ground = try track([80, 4], bends: [0.01, 0.05], length: 5)
        let lap = try LapSimulation(car(force: 8000, friction: 1), efficiency: 1).run(ground)
        let bend = (gravity * 20).squareRoot()
        for back in [20, 30] {
            let before = integrate(from: bend * bend, over: Double(back)) { 2 * self.gravity * max(1 - pow($0 * 0.01 / self.gravity, 2), 0).squareRoot() }.squareRoot()
            #expect(abs(lap.speeds[80 - back / 5] / before - 1) < 0.003, "\(lap.speeds[80 - back / 5]) m/s \(back) m before, against \(before)")
        }
    }

    @Test func acceleratingInABendLeavesLessGripForTheEngine() throws {
        // From rest round a bend of 200 m radius (cap 44.3 m/s) on a front-driven car with its weight 60 % on the driven wheels and none
        // shifted (centre of mass on the ground), the pull is g · 0.6 √(μ² − (v² k / g)²): the speeds along it are that equation's.
        let ground = try track([120], bends: [0.005], length: 5)
        let lap = try LapSimulation(car(force: 60_000, friction: 1, drive: .front, frontShare: 0.6, height: 0), efficiency: 1).run(ground)
        for place in [100, 300, 600] {
            let expected = integrate(from: 0, over: Double(place)) { 2 * self.gravity * 0.6 * max(1 - pow($0 * 0.005 / self.gravity, 2), 0).squareRoot() }.squareRoot()
            #expect(abs(lap.speeds[place / 5] / expected - 1) < 0.003, "\(lap.speeds[place / 5]) m/s at \(place) m against \(expected)")
        }
    }

    @Test func theTorqueBetweenTheTablesPointsIsInterpolated() throws {
        // 60 N·m at 1000 rpm rising to 240 at 6000 through a gear of 5 on 0.2905 m wheels and 1000 kg, held at 60 below the first point:
        // the speed's square gains 2 T(rpm) · 5 / (r · m) a metre, integrated by Runge–Kutta from the standstill.
        var spec = car(force: 0)
        spec.torque = [[1000, 60], [6000, 240]]
        spec.gears = [5]
        spec.maxRPM = 6000
        let radius = spec.tire.radius
        let lap = try LapSimulation(spec, efficiency: 1).run(try track([60], bends: [0], length: 5))
        for place in [20, 100, 200] {
            let expected = integrate(from: 0, over: Double(place)) { (square: Double) -> Double in
                let revs = square.squareRoot() / radius * 5 * 30 / .pi
                return 2 * (revs <= 1000 ? 60 : 60 + 180 * (revs - 1000) / 5000) * 5 / radius / 1000
            }.squareRoot()
            #expect(abs(lap.speeds[place / 5] / expected - 1) < 0.002, "\(lap.speeds[place / 5]) m/s at \(place) m against \(expected)")
        }
    }

    @Test func aFlyingLapStartsFromItsSlowestPoint() throws {
        // 500 m of straight round a bend of 30 m radius and 20 m long (17.15 m/s) on tyres of grip 1: the car leaves the bend at its speed,
        // pulls at 5.97 m/s² to where braking at g takes it back to that speed at the bend's start, 311 m on, at 63.3 m/s: 7.73 + 4.70 +
        // 1.17 = 13.60 s a lap, wherever the track's first stretch is.
        let (pull, brake, bend) = (5.969_53, gravity, (gravity * 30).squareRoot())
        let peak = (bend * bend + 2 * pull * brake * 500 / (pull + brake)).squareRoot()
        let expected = (peak - bend) / pull + (peak - bend) / brake + 20 / bend
        let spec = car(force: 8000, friction: 1)
        for counts in [[100, 20, 400], [500, 20, 0], [0, 20, 500], [250, 20, 250]] {
            let lap = try LapSimulation(spec, efficiency: 1).run(try track(counts, bends: [0, 1.0 / 30, 0], closed: true))
            #expect(abs(lap.time / expected - 1) < 0.002 && lap.speeds.first == lap.speeds.last, "\(counts): \(lap.time) s against \(expected)")
            #expect(abs(lap.speeds[counts[0]] / bend - 1) < 1e-9, "\(counts): \(lap.speeds[counts[0]]) m/s at the bend")
        }
    }

    @Test func aStretchEndsNoFasterThanItsBendAllows() throws {
        // A bend of 50 m radius taken in one stretch of 100 m from rest would gain 34.6 m/s by its end, but the tyres hold 22.14 m/s of it.
        let lap = try LapSimulation(car(force: 8000, friction: 1), efficiency: 1).run(try track([1, 1], bends: [0.02, 0], length: 100))
        #expect(abs(lap.speeds[1] / (gravity * 50).squareRoot() - 1) < 1e-9, "\(lap.speeds[1]) m/s")
    }

    @Test func aSlopeCostsTheClimbAndPaysTheDescent() throws {
        // 200 m at a rise of 0.1 in 1 (sine 0.0995) on 5000 N and 1000 kg: g sin θ off or on the 5 m/s².
        let sine = 0.1 / 1.01.squareRoot()
        for (gradient, pull) in [(0.1, 5 - gravity * sine), (-0.1, 5 + gravity * sine)] {
            let lap = try LapSimulation(car(force: 5000), efficiency: 1).run(try track([200], bends: [0], gradient: gradient))
            #expect(abs(lap.time / (2 * 200.0 / pull).squareRoot() - 1) < 1e-9, "gradient \(gradient): \(lap.time) s")
        }
    }

    @Test func thinnerAirRaisesTheTopSpeed() throws {
        // 2000 N against the drag of 0.3 · 2 m² and the tyres' rolling, 0.002 of the weight on asphalt and 24 times that on sand (0.3 against
        // 0.0125): the top speed √(2 (F − R) / (ρ Cd A)) in the air of the altitude, 30 km on to reach it.
        let ground = WorldAtmosphere.standard, pull = 2000.0
        for (surface, rolling) in [(WorldSurface.asphalt, 0.002), (.sand, 0.048)] {
            for altitude in [0.0, 3000] {
                let lap = try LapSimulation(car(force: pull, drag: 0.3, rolling: 0.002), on: surface, efficiency: 1)
                    .run(try track([300], bends: [0], length: 100, altitude: altitude))
                let top = (2 * (pull - rolling * 1000 * gravity) / (ground.at(altitude).density * 0.6)).squareRoot()
                #expect(abs((lap.speeds.last ?? 0) / top - 1) < 1e-6, "\(surface) at \(altitude) m: \(lap.speeds.last ?? 0) m/s against \(top)")
            }
        }
    }

    @Test func theEnginesTorqueReachesTheWheelsThroughTheGearAndTheFinalDrive() throws {
        // 300 N·m (held beyond the table's last point, 4000 rpm) through first 3 and final 4 on 0.2905 m wheels at efficiency 0.9:
        // 300 · 12 · 0.9 / 0.2905 = 11 153 N on 1000 kg from the standstill, and in a higher gear less pull but more speed: the best gear at
        // each speed is the one that pulls hardest.
        var spec = car(force: 0, friction: 3)
        spec.torque = [[500, 300], [4000, 300]]
        spec.gears = [3, 1.5]
        spec.finalDrive = 4
        spec.maxRPM = 6000
        let lap = try LapSimulation(spec, efficiency: 0.9).run(try track([100], bends: [0]))
        let first = 300 * 12 * 0.9 / spec.tire.radius / 1000
        #expect(abs(lap.speeds[1] * lap.speeds[1] / 2 / first - 1) < 1e-3, "\(lap.speeds[1] * lap.speeds[1] / 2) m/s² against \(first)")
        // First gear is at 6000 rpm at 6000 · 2π / 60 · 0.2905 / 12 = 15.21 m/s, second at twice that, 30.42 m/s, where the engine cuts
        // out: the car goes no faster than that, within the last stretch's overshoot.
        #expect(abs((lap.speeds.max() ?? 0) / 30.42 - 1) < 0.02, "\(lap.speeds.max() ?? 0) m/s")
    }

    @Test func aBendLeavesWhatItDoesNotTakeOfTheGrip() {
        // v² k / g of the grip goes sideways, the rest, √(μ² − (v² k / g)²), is left to push or brake with: 15 m/s round 50 m of
        // radius on a slope of cosine 0.98.
        let left = LapSimulation.longitudinalGrip(friction: 1, speed: 15, curvature: 1.0 / 50, cosine: 0.98)
        let sideways = 15 * 15 / 50 / (9.80665 * 0.98)
        #expect(abs(left - (1 - sideways * sideways).squareRoot()) < 1e-12 && abs(left - 0.88361) < 1e-4, "\(left)")
        #expect(LapSimulation.longitudinalGrip(friction: 1, speed: 40, curvature: 1.0 / 50, cosine: 1) == 0)
    }

    @Test func aTrackThatCannotBeRunIsRefused() throws {
        // A closed track with no bend has nothing to start from, and a car that cannot climb a slope of 0.6 from rest stalls.
        let straight = try track([10], bends: [0], closed: true)
        #expect(throws: LapSimulation.Failure.self) { try LapSimulation(car(force: 8000)).run(straight) }
        let wall = try track([10], bends: [0], gradient: 0.6)
        #expect(throws: LapSimulation.Failure.self) { try LapSimulation(car(force: 3000)).run(wall) }
    }
}
