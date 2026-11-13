import Foundation
import Testing
import simd
import CrucibleWorld

@testable import CrucibleRocket

/// A flight from a pad on the turning WGS 84 Earth: the spin lightens the pad, Coriolis bends a shot, and the pad carries the Earth's turn.
@Suite struct RocketTurningEarthTests {
    private let degree = Double.pi / 180

    /// The model airframe of the flight tests, 1 kg that does not burn away, on `engine`.
    private func body(_ engine: RocketEngine) -> RocketStage {
        let model = RocketAirframe(
            nose: .init(shape: .ogive, length: 0.07, diameter: 0.025), sections: [.tube(length: 0.3)],
            fins: [.init(count: 3, rootChord: 0.05, tipChord: 0.025, span: 0.04, sweep: 0.025, position: 0.32, thickness: 0.002)], roughness: 20e-6)
        return RocketStage(
            airframe: model, dryMass: 1, dryCentre: 0.2, dryInertia: 1 * 0.37 * 0.37 / 12, engine: engine, propellantCentre: 0.33, nozzle: 0.37,
            separation: 0, parachute: nil)
    }

    @Test func theTurningEarthLightensThePad() throws {
        // Pushed up at 9.79 N a kilogram rises on the equator of the turning ellipsoid, where the pull less the spin's ω²a is the normal
        // gravity 9.7803 m/s² of WGS 84: ½ (9.79 − 9.7803) t², 0.484 m after 10 s, within 1 %. Near the pole, pulled by 9.83, and on the
        // still sphere, pulled by 9.82, it stays.
        let push = RocketEngine.steady(thrust: 9.79, massFlow: 0, burnTime: 10, exitArea: 0)
        func risen(_ earth: RocketEarth) throws -> Double {
            let flight = try RocketFlight.fly([body(push)], launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 1, earth: earth), duration: 10)
            return try #require(flight.samples.last).altitude
        }
        let equator = try risen(.wgs84(latitude: 0, longitude: 0)), expected = 0.5 * (9.79 - 9.7803253359) * 100
        #expect(abs(equator / expected - 1) < 0.01, "\(equator) m against \(expected)")
        // It leaves the pad at once and creeps up its rail, which turns with the Earth, without leaving its line by 0.01 mm.
        let creeping = try RocketFlight.fly([body(push)], launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 1, earth: .wgs84(latitude: 0, longitude: 0)), duration: 10)
        let last = try #require(creeping.samples.last)
        #expect(try #require(creeping.events.first { $0.name == "liftoff" }).time < 0.01 && abs(last.position.x) < 1e-5 && abs(last.position.y) < 1e-5, "\(last.position)")
        #expect(try risen(.wgs84(latitude: 89 * degree, longitude: 0)) < 1e-6 && risen(.sphere) < 1e-6)
    }

    @Test func aShotDriftsAsCoriolisSays() throws {
        // At 45° N, from a pad 100 km up where the air is too thin to matter, a kilogram shot straight up at 100 m/s comes back down west
        // of the pad by (4/3) ω cos φ v₀³ / g², 0.759 m with g 9.50 m/s² there, within 3 % (0.761 when this was written; a point mass
        // flown apart in the same field came down 0.759 m west).
        let latitude = 45 * degree, height = 100_000.0
        let shot = RocketEngine.steady(thrust: 10_000, massFlow: 0, burnTime: 0.01, exitArea: 0)
        let flight = try RocketFlight.fly(
            [body(shot)], launch: RocketLaunch(altitude: height, elevation: .pi / 2, railLength: 0, earth: .wgs84(latitude: latitude, longitude: 30 * degree)),
            duration: 60)
        let landed = try #require(flight.samples.last), g = WorldEllipsoid.normalGravity(latitude: latitude, height: height)
        let speed = flight.burnout.speed
        let west = 4.0 / 3 * WorldEllipsoid.rotation * cos(latitude) * speed * speed * speed / (g * g)
        #expect(flight.events.map(\.name).contains("landing") && abs(-landed.position.x / west - 1) < 0.03, "\(landed.position) against \(west) m west, \(speed) m/s")
    }

    @Test func upTurnsWithTheEarth() {
        // A point that stays over the ground, its pad's place turned with the Earth for a quarter of an hour: it finds the same height
        // and its up, east and north turned with it, a quarter-hour's turn of the Earth from where they were.
        let latitude = 50 * degree, longitude = 30 * degree, ground = RocketGround(.wgs84(latitude: latitude, longitude: longitude), height: 120)
        let later = 900.0, turn = WorldEllipsoid.rotation * later
        let carried = ground.inertial(ground.pad, later), here = ground.place(carried, later)
        let up = ground.inertial(ground.up, later), east = ground.inertial(ground.east, later)
        #expect(abs(here.height - 120) < 1e-6 && simd_length(here.up - up) < 1e-9 && simd_length(here.east - east) < 1e-9, "\(here)")
        #expect(abs(simd_dot(up, ground.up) - (pow(ground.up.z, 2) + (1 - pow(ground.up.z, 2)) * cos(turn))) < 1e-12)
    }

    @Test func thePadCarriesTheEarthsTurn() throws {
        // A rocket that cannot lift itself stays on the pad, still over the ground, while the pad goes round with the Earth: east at
        // ω (N + h) cos φ, 465.1 m/s on the equator, 329 m/s at 45°.
        let weak = RocketEngine.steady(thrust: 1, massFlow: 0, burnTime: 1, exitArea: 0)
        for latitude in [0.0, 45 * degree] {
            let flight = try RocketFlight.fly([body(weak)], launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 1, earth: .wgs84(latitude: latitude, longitude: 0)), duration: 2)
            let pad = WorldEllipsoid.position(latitude: latitude, longitude: 0, height: 0)
            let carried = WorldEllipsoid.rotation * (pad.x * pad.x + pad.y * pad.y).squareRoot()
            #expect(abs(simd_length(flight.burnoutVelocity) - carried) < 1e-6 && flight.apogee == 0 && flight.maxSpeed < 1e-9, "\(flight.burnoutVelocity)")
            #expect(abs(simd_length(flight.burnoutPosition - pad) - carried * 1) < 1e-3, "it went round with the pad for the second it burnt")
        }
    }
}
