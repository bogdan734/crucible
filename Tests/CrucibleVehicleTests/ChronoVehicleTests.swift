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

    @Test func whatTheBridgeCannotDoIsSaid() async throws {
        await #expect(throws: ChronoVehicle.Failure("model trabant is none of bmw_e90, sedan")) {
            _ = try await ChronoVehicle().run(.init(model: "trabant", test: .acceleration), timeout: 60)
        }
        await #expect(throws: ChronoVehicle.Failure("braking needs from, the speed it starts at")) {
            _ = try await ChronoVehicle().run(.init(model: "bmw_e90", test: .braking), timeout: 60)
        }
    }
}
