import CrucibleWorld
import Foundation
import Testing
import simd

@testable import CrucibleDrone

/// Missions flown by the quadcopter of `MulticopterTests` by its instruments: points in order, a hold in a gusty wind, the way home.
@Suite(.serialized) struct MissionTests {
    @Test func itFliesASquareAndLandsAtHome() throws {
        // Up 5 m, round a square of 10 m and down again: each point reached in order and no sooner than its 10 m allow at 5 m/s,
        // and down within a metre of home, the satellites' spread being what it is.
        let (quad, _) = try MulticopterTests.hovering()
        var flight = Flight(quad, seed: 5)
        let points: [SIMD3<Double>] = [[0, 0, 5], [10, 0, 5], [10, 10, 5], [0, 10, 5], [0, 0, 5]]
        let log = try flight.fly(Mission(legs: points.map { .goTo($0) } + [.land]), for: 120)
        #expect(log.legsDone.count == 6 && log.landed != nil, "\(log.legsDone)")
        #expect(zip(log.legsDone, log.legsDone.dropFirst()).dropFirst().prefix(4).allSatisfy { $1 - $0 > 2 }, "\(log.legsDone)")
        #expect(simd_length(SIMD2((log.landed ?? SIMD3(9, 9, 9)).x, (log.landed ?? SIMD3(9, 9, 9)).y)) < 1, "\(String(describing: log.landed))")
        // It went round the square: the farthest point of its track is near (10, 10).
        let far = log.positions.max { simd_length($0) < simd_length($1) } ?? SIMD3()
        #expect(simd_length(SIMD2(far.x - 10, far.y - 10)) < 1.5 && log.drawn > 0, "\(far)")
    }

    /// A minute's hold at 5 m in `wind` and `gusts`: the true positions and the attitudes' up from five seconds into it, and the log.
    private func hold(_ wind: SIMD3<Double>, _ gusts: WorldGusts?) throws -> (positions: [SIMD3<Double>], ups: [SIMD3<Double>], log: Flight.Log) {
        var flight = Flight(try MulticopterTests.hovering().0, seed: 9)
        (flight.wind, flight.gusts) = (wind, gusts)
        let log = try flight.fly(Mission(legs: [.goTo([0, 0, 5]), .hold(60)]), for: 75)
        let start = log.legsDone.first ?? 0
        let kept = zip(log.times, zip(log.positions, log.attitudes)).filter { $0.0 > start + 5 && $0.0 < start + 60 }.map(\.1)
        return (kept.map(\.0), kept.map { $0.1.act(SIMD3(0, 0, 1)) }, log)
    }

    private func spread(_ values: [Double]) -> Double { (values.map { $0 * $0 }.reduce(0, +) / Double(values.count)).squareRoot() }

    @Test func itHoldsItsPlaceInAGustyWind() throws {
        // At 5 m in a wind of 5 m/s with light turbulence on it, held for a minute: within 0.3 m of the point across on average and
        // 0.6 m at most, within 0.25 m up, the barometer and the accelerometer's bias found; the hold a minute long.
        let gusty = try hold([5, 0, 0], .light)
        let across = gusty.positions.map { simd_length(SIMD2($0.x, $0.y)) }, up = gusty.positions.map { $0.z - 5 }
        #expect(spread(across) < 0.3 && (across.max() ?? 9) < 0.6 && spread(up) < 0.25, "\(spread(across)) \(across.max() ?? 9) \(spread(up))")
        #expect(gusty.log.legsDone.count == 2 && abs(gusty.log.legsDone[1] - gusty.log.legsDone[0] - 60) < 0.01 && gusty.log.drawn < 0.3)
        // It leans into the wind: in the steady wind by atan(½ρCdA w² / mg), 3.0°; the gusts on top shake it across the wind more
        // than the satellites' error alone does.
        let steady = try hold([5, 0, 0], nil), calm = try hold(SIMD3(), nil)
        let lean = { (ups: [SIMD3<Double>]) in asin(ups.map(\.x).reduce(0, +) / Double(ups.count)) }
        #expect(abs(lean(steady.ups) + atan(0.5 * 1.225 * 0.05 * 25 / (1.5 * 9.80665))) < 0.2 * .pi / 180, "\(lean(steady.ups) * 180 / .pi)")
        #expect(lean(gusty.ups) < -1.5 * .pi / 180 && abs(lean(calm.ups)) < 0.2 * .pi / 180, "\(lean(gusty.ups) * 180 / .pi)")
        #expect(spread(gusty.positions.map(\.y)) > 1.25 * spread(steady.positions.map(\.y)), "\(spread(gusty.positions.map(\.y))) \(spread(steady.positions.map(\.y)))")
        // Flying by its navigator, it holds no closer than its satellites let it: some centimetres off even in calm air.
        #expect(spread(calm.positions.map { simd_length(SIMD2($0.x, $0.y)) }) > 0.03)
    }

    @Test func theGroundHoldsItUp() throws {
        // Sent to a point under the ground, it stays on the ground and goes on with its legs: not landed, for it was not landing.
        var flight = Flight(try MulticopterTests.hovering().0, seed: 4)
        let log = try flight.fly(Mission(legs: [.goTo([3, 0, -2]), .hold(5)]), for: 10)
        #expect(log.landed == nil && log.positions.allSatisfy { $0.z >= 0 } && (log.positions.last?.z ?? 1) < 0.01, "\(String(describing: log.positions.last))")
    }

    @Test func returningHomeItClimbsFirst() throws {
        // Out to 20 m along x at 2 m up, then home at 15 m: it climbs to near 15 m before it has come 2 m back, and lands within a
        // metre of where it took off.
        let (quad, _) = try MulticopterTests.hovering()
        var flight = Flight(quad, seed: 2)
        let log = try flight.fly(Mission(legs: [.goTo([20, 0, 2]), .returnHome(height: 15), .land]), for: 90)
        let out = log.legsDone.first ?? 0
        let climbed = zip(log.times, log.positions).first { $0.0 > out && $0.1.z > 14 }
        #expect((climbed?.1.x ?? 0) > 18, "\(String(describing: climbed))")
        // Over home at the height it was to return at.
        let over = zip(log.times, log.positions).first { $0.0 >= (log.legsDone.count > 1 ? log.legsDone[1] : 0) }?.1 ?? SIMD3()
        #expect(abs(over.z - 15) < 0.4 && simd_length(SIMD2(over.x, over.y)) < 0.7, "\(over)")
        #expect(log.landed.map { simd_length(SIMD2($0.x, $0.y)) < 1 } == true && log.legsDone.count == 3, "\(String(describing: log.landed)) \(log.legsDone)")
    }
}
