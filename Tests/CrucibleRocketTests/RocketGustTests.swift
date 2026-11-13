import Foundation
import Testing
import simd
import CrucibleWorld

@testable import CrucibleRocket

/// A flight through gusts: Dryden's turbulence near the ground blown on the air the rocket flies through.
@Suite struct RocketGustTests {
    /// The model of the flight tests: 25 mm, 60 g dry, 15 N for 1.2 s on 12 g, off a metre of rail straight up.
    private func flight(gusts: WorldGusts?, seed: UInt64) throws -> RocketFlight.Result {
        let model = RocketAirframe(
            nose: .init(shape: .ogive, length: 0.07, diameter: 0.025), sections: [.tube(length: 0.3)],
            fins: [.init(count: 3, rootChord: 0.05, tipChord: 0.025, span: 0.04, sweep: 0.025, position: 0.32, thickness: 0.002)], roughness: 20e-6)
        let stage = RocketStage(
            airframe: model, dryMass: 0.06, dryCentre: 0.2, dryInertia: 0.06 * 0.37 * 0.37 / 12,
            engine: .steady(thrust: 15, massFlow: 0.01, burnTime: 1.2, exitArea: 0), propellantCentre: 0.33, nozzle: 0.37, separation: 0, parachute: nil)
        return try RocketFlight.fly([stage], launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 1, gusts: gusts, gustSeed: seed), duration: 60)
    }

    @Test func gustsScatterAModelRocketsFlight() throws {
        // In still air it climbs straight to an apogee over the pad. In moderate gusts each of twelve seeds flies its own way: the apogees
        // scatter by more than a metre about the still one, within 10 % of it, and lie metres off over the ground; the same seed flies the
        // same.
        let still = try flight(gusts: nil, seed: 0)
        let off = { (result: RocketFlight.Result) -> Double in (result.apogeePosition.x * result.apogeePosition.x + result.apogeePosition.y * result.apogeePosition.y).squareRoot() }
        #expect(off(still) < 1e-6)
        let gusty = try (1...12).map { try flight(gusts: .moderate, seed: UInt64($0)) }
        let apogees = gusty.map(\.apogee), mean = apogees.reduce(0, +) / 12
        let spread = (apogees.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / 12).squareRoot()
        #expect(spread > 1 && abs(mean / still.apogee - 1) < 0.1, "apogees \(apogees) against \(still.apogee)")
        #expect(gusty.allSatisfy { off($0) > 1 }, "\(gusty.map(off))")
        #expect(try flight(gusts: .moderate, seed: 5).apogee == gusty[4].apogee)
        // The gusts change as it flies through them: on the climb after burnout its angle of attack keeps rising and falling, at least ten
        // peaks over 0.2° in every flight (some 30 when this was written; a gust that stood still would leave none).
        for result in gusty {
            let attack = result.samples.filter { $0.time > 2 && $0.time < result.apogeeTime - 0.5 }.map { $0.angleOfAttack * 180 / .pi }
            let peaks = (1..<(attack.count - 1)).filter { attack[$0] > attack[$0 - 1] && attack[$0] >= attack[$0 + 1] && attack[$0] > 0.2 }.count
            #expect(peaks >= 10, "\(peaks) peaks")
        }
    }

    @Test func theGustsBlowAlongTheWindAcrossItAndUp() {
        // From the west the wind blows east: along is east, across it to the left north, up is up; in still air along is east too.
        let (up, east, north) = (SIMD3<Double>(1, 0, 0), SIMD3<Double>(0, 1, 0), SIMD3<Double>(0, 0, 1))
        for from in [270 * Double.pi / 180, nil] {
            let axes = RocketFlight.gustAxes(windFrom: from, up: up, east: east, north: north)
            #expect(simd_length(axes.along - east) < 1e-12 && simd_length(axes.across - north) < 1e-12 && axes.up == up, "\(axes)")
        }
        // From the north it blows south, and its left is east.
        let southward = RocketFlight.gustAxes(windFrom: 0, up: up, east: east, north: north)
        #expect(simd_length(southward.along + north) < 1e-12 && simd_length(southward.across - east) < 1e-12)
    }
}
