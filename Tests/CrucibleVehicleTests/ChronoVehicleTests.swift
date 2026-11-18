import Foundation
import Testing

@testable import CrucibleVehicle

private let bridgeIsThere = ChronoVehicle.isAvailable()

/// Chrono's BMW E90 driven through the bridge: its acceleration within the bounds its power and its grip set, its braking a
/// steady deceleration a tyre can give. Waits for `vendor/chrono/bridge` (scripts/build-vehicle).
@Suite(.serialized, .enabled(if: bridgeIsThere, "vendor/chrono/bridge/crucible_vehicle is not built")) struct ChronoVehicleTests {
    @Test func theE90AcceleratesWithinWhatItsPowerAndGripAllow() async throws {
        // Full throttle from rest to 60, 100 and 160 km/h: in order, the gears rising, and never faster than its 200 kW could
        // give the car's kinetic energy, nor than 1 g of grip; as Chrono's model has it now, 3.80, 7.46 and 15.71 s.
        let answer = try await ChronoVehicle().run(.init(model: "bmw_e90", test: .acceleration, speeds: [16.6667, 27.7778, 44.4444]), timeout: 300)
        #expect(answer.reached.map(\.speed) == [16.6667, 27.7778, 44.4444], "\(answer.reached)")
        for reached in answer.reached {
            #expect(reached.time > 0.5 * answer.mass * reached.speed * reached.speed / 200_000 && reached.time > reached.speed / 9.81, "\(reached)")
        }
        let times = answer.reached.map(\.time)
        #expect(abs(times[0] - 3.80) < 0.08 && abs(times[1] - 7.46) < 0.15 && abs(times[2] - 15.71) < 0.3, "\(times)")
        let gears = answer.samples.map { $0[3] }
        #expect(zip(gears, gears.dropFirst()).allSatisfy { $0 <= $1 } && (gears.last ?? 0) >= 4, "\(Set(gears))")
    }

    @Test func theE90BrakesAsASteadyDecelerationWould() async throws {
        // From 100 km/h, the brake held down: the time is what a steady deceleration over that distance takes, 2 d / v, and the
        // deceleration is one a road tyre gives, 0.7 to 1.2 g.
        let answer = try await ChronoVehicle().run(.init(model: "bmw_e90", test: .braking, from: 27.7778), timeout: 300)
        let stop = try #require(answer.stop)
        #expect(abs(stop.time / (2 * stop.distance / 27.7778) - 1) < 0.05, "\(stop)")
        let deceleration = 27.7778 * 27.7778 / (2 * stop.distance) / 9.81
        #expect(deceleration > 0.7 && deceleration < 1.2, "\(deceleration) g over \(stop.distance) m")
    }

    @Test func theAntilockSystemStopsTheE90ShorterThanLockedWheels() async throws {
        // From 100 km/h: a locked tyre slides with less grip than its peak (TMeasy), so the stop with the antilock system is the
        // shorter; as Chrono's E90 has it now, 39.9 m against 41.5 m.
        let vehicle = ChronoVehicle()
        let eased = try #require(try await vehicle.run(.init(model: "bmw_e90", test: .braking, from: 27.7778), timeout: 300).stop)
        let locked = try #require(try await vehicle.run(.init(model: "bmw_e90", test: .braking, from: 27.7778, antilock: false), timeout: 300).stop)
        #expect(eased.distance < 0.98 * locked.distance, "\(eased) against \(locked)")
        #expect(abs(eased.distance - 39.9) < 0.6 && abs(locked.distance - 41.5) < 0.6, "\(eased) against \(locked)")
    }

    @Test func downhillTheStopIsAsLongAsTheSlopeMakesIt() async throws {
        // From 100 km/h down a 10 % slope, θ = atan 0.1: gravity takes sin θ of the weight from the brakes' cos θ μ, so the stop
        // grows by μ / (μ cos θ − sin θ), μ the grip the flat stop shows (v² / 2gd); within 3 % (drag and rolling help both).
        let vehicle = ChronoVehicle()
        let flat = try #require(try await vehicle.run(.init(model: "bmw_e90", test: .braking, from: 27.7778), timeout: 300).stop)
        let slope = try #require(
            try await vehicle.run(.init(model: "bmw_e90", test: .braking, from: 27.7778, profile: [[0, 200], [2000, 0]]), timeout: 300).stop)
        let grip = 27.7778 * 27.7778 / (2 * 9.81 * flat.distance), angle = atan(0.1)
        let expected = flat.distance * grip / (grip * cos(angle) - sin(angle))
        #expect(abs(slope.distance / expected - 1) < 0.03, "\(slope.distance) m against \(expected) m")
    }

    @Test func aLevelProfileIsTheFlatRoad() async throws {
        // A road built from a level profile stops the car where the flat road does, within 1 %.
        let vehicle = ChronoVehicle()
        let flat = try #require(try await vehicle.run(.init(model: "bmw_e90", test: .braking, from: 27.7778), timeout: 300).stop)
        let level = try #require(
            try await vehicle.run(.init(model: "bmw_e90", test: .braking, from: 27.7778, profile: [[0, 0], [1000, 0], [2000, 0]]), timeout: 300).stop)
        #expect(abs(level.distance / flat.distance - 1) < 0.01, "\(level.distance) m against \(flat.distance) m")
    }

    @Test func theE90HoldsTheSkidpadAsItsTyresGrip() async throws {
        // Round 300 ft (45.72 m), faster and faster: it holds 0.8-1.0 g as road tyres do (0.914 g at 20.2 m/s now); on ground of half
        // the grip, about half that (load moving outward costs less there: 0.57 of it now).
        let vehicle = ChronoVehicle()
        var request = ChronoVehicle.Request(model: "bmw_e90", test: .skidpad, duration: 150)
        let grippy = try #require(try await vehicle.run(request, timeout: 300).skidpad)
        request.friction = 0.45
        let slippery = try #require(try await vehicle.run(request, timeout: 300).skidpad)
        #expect(grippy.radius == 45.72 && abs(grippy.lateral - grippy.speed * grippy.speed / 45.72) < 1e-9)
        #expect(grippy.lateral / 9.81 > 0.8 && grippy.lateral / 9.81 < 1.0 && abs(grippy.lateral / 9.81 - 0.914) < 0.03, "\(grippy)")
        #expect(slippery.lateral / grippy.lateral > 0.45 && slippery.lateral / grippy.lateral < 0.65, "\(slippery)")
    }

    @Test func whatTheBridgeCannotDoIsSaid() async throws {
        await #expect(throws: ChronoVehicle.Failure("model trabant is none of bmw_e90, sedan")) {
            _ = try await ChronoVehicle().run(.init(model: "trabant", test: .acceleration), timeout: 60)
        }
        await #expect(throws: ChronoVehicle.Failure("braking needs from, the speed it starts at")) {
            _ = try await ChronoVehicle().run(.init(model: "bmw_e90", test: .braking), timeout: 60)
        }
        await #expect(throws: ChronoVehicle.Failure("profile needs two or more [m along, m up] points with m along rising")) {
            _ = try await ChronoVehicle().run(.init(model: "bmw_e90", test: .acceleration, profile: [[0, 0], [0, 5]]), timeout: 60)
        }
    }
}
