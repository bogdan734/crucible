import Foundation
import Testing
import simd
import CrucibleWorld

@testable import CrucibleRocket

/// Launchers to orbit: the upper stage steered to a circle at its height and cut off there, and a launcher of the Saturn V's class against
/// what its makers published.
@Suite struct RocketLauncherTests {
    @Test func aSaturnVClassPutsItsMassInLowOrbit() throws {
        // From pad 39A at 72° east of north, the S-IC's gravity turn, then the S-II and the S-IVB steered to 185 km and cut off at the
        // circle's speed: the S-II lofts over its target and tops out on the way (233 km when this was written, as Apollo's did), the
        // orbit lies within 15 km of 185 km at both ends (183 by 192), and what the S-IVB carries there, itself, its propellant left
        // and the spacecraft, is within 15 % of the 140 t NASA gives for Saturn V to that orbit (135 t; the S-IVB burnt 142 s to get
        // there, Apollo 11's 147).
        let launcher = RocketLaunchers.saturnV
        let flight = try RocketFlight.fly(launcher.stages, launch: launcher.launch, duration: 900, step: 0.01, guidance: launcher.guidance)
        #expect(flight.events.map(\.name) == ["liftoff", "burnout", "separation", "apogee", "burnout", "separation", "cutoff"], "\(flight.events.map(\.name))")
        let orbit = RocketOrbit(position: flight.burnoutPosition, velocity: flight.burnoutVelocity)
        #expect(abs(orbit.perigeeAltitude - 185_000) < 15_000 && abs(orbit.apogeeAltitude - 185_000) < 15_000, "\(orbit.perigeeAltitude) to \(orbit.apogeeAltitude) m")
        let inOrbit = try #require(flight.samples.last).mass
        #expect(abs(inOrbit / 140_000 - 1) < 0.15, "\(inOrbit) kg in orbit")
        // As computed, held so a change to the steering shows: 134.63 t, the S-IVB's burn 142.4 s, the orbit 182.9 by 192.1 km.
        let ignition = try #require(flight.events.last { $0.name == "separation" }).time, cutoff = try #require(flight.events.last).time
        #expect(abs(inOrbit - 134_632) < 700 && abs(cutoff - ignition - 142.4) < 1, "\(inOrbit) kg, \(cutoff - ignition) s")
        #expect(abs(orbit.perigeeAltitude - 182_950) < 1000 && abs(orbit.apogeeAltitude - 192_060) < 1000)
    }

    @Test func theUpperStageCutsOffAtTheCirclesSpeed() throws {
        // Cut off, the last stage keeps the propellant it did not burn and pushes no more: its mass holds from the cutoff on, and its
        // speed across the radius is the circle's, √(μ/r), within 0.5 %.
        let launcher = RocketLaunchers.saturnV
        let flight = try RocketFlight.fly(launcher.stages, launch: launcher.launch, duration: 900, step: 0.01, guidance: launcher.guidance)
        let cutoff = try #require(flight.events.first { $0.name == "cutoff" })
        let after = flight.samples.filter { $0.time > cutoff.time + 0.1 }
        #expect(after.count > 10 && after.allSatisfy { $0.mass == after[0].mass && $0.thrust == 0 })
        let radius = simd_length(flight.burnoutPosition), up = flight.burnoutPosition / radius
        let across = simd_length(flight.burnoutVelocity - simd_dot(flight.burnoutVelocity, up) * up)
        #expect(abs(across / (WorldEllipsoid.gravitationalParameter / radius).squareRoot() - 1) < 0.005, "\(across) m/s")
    }

    @Test func aFalcon9ClassCarriesAboutItsPublishedPayload() throws {
        // Expendable, from SLC-40 due east to a circle at 200 km: with 85 % of SpaceX's 22.8 t it reaches the orbit and is cut off at
        // the circle's speed; with 115 % the second stage burns out first. The stages' masses are estimates, so the published payload
        // is matched within that band, not to the tonne.
        func flown(_ share: Double) throws -> RocketFlight.Result {
            let launcher = RocketLaunchers.falcon9(payload: share * 22_800)
            return try RocketFlight.fly(launcher.stages, launch: launcher.launch, duration: 900, step: 0.01, guidance: launcher.guidance)
        }
        let (light, heavy) = (try flown(0.85), try flown(1.15))
        #expect(light.events.contains { $0.name == "cutoff" } && !heavy.events.contains { $0.name == "cutoff" }, "\(light.events.map(\.name)), \(heavy.events.map(\.name))")
        let orbit = RocketOrbit(position: light.burnoutPosition, velocity: light.burnoutVelocity)
        #expect(abs(orbit.perigeeAltitude - 200_000) < 15_000 && abs(orbit.apogeeAltitude - 200_000) < 15_000, "\(orbit.perigeeAltitude) to \(orbit.apogeeAltitude) m")
        // As computed with the published 22.8 t, held so a change to the masses, the engines or the steering shows: 29.80 t in orbit,
        // 3.0 t of it propellant the second stage did not need; its burn 363.5 s of the 374 s it has; the orbit 199.5 by 214.1 km.
        // (Before the nose had its wave drag above Mach 1, 24.11.2026: 30.52 t, 361.0 s, 199.9 by 213.0 km.)
        let full = try flown(1)
        let ignition = try #require(full.events.first { $0.name == "separation" }).time, cutoff = try #require(full.events.first { $0.name == "cutoff" }).time
        let inOrbit = try #require(full.samples.last).mass, circle = RocketOrbit(position: full.burnoutPosition, velocity: full.burnoutVelocity)
        #expect(abs(inOrbit - 29_796) < 150 && abs(cutoff - ignition - 363.55) < 1, "\(inOrbit) kg, \(cutoff - ignition) s")
        #expect(abs(circle.perigeeAltitude - 199_480) < 1000 && abs(circle.apogeeAltitude - 214_090) < 1000, "\(circle.perigeeAltitude) to \(circle.apogeeAltitude) m")
    }

    @Test func anElectronClassCarriesAboutItsPublishedPayload() throws {
        // From Mahia due east to a circle at 200 km: with 85 % of Rocket Lab's 300 kg it reaches the orbit, with 115 % it does not.
        func flown(_ share: Double) throws -> RocketFlight.Result {
            let launcher = RocketLaunchers.electron(payload: share * 300)
            return try RocketFlight.fly(launcher.stages, launch: launcher.launch, duration: 900, step: 0.01, guidance: launcher.guidance)
        }
        let (light, heavy) = (try flown(0.85), try flown(1.15))
        #expect(light.events.contains { $0.name == "cutoff" } && !heavy.events.contains { $0.name == "cutoff" }, "\(light.events.map(\.name)), \(heavy.events.map(\.name))")
        // As computed with the published 300 kg, held so a change shows: staged at 121.6 s and 72.2 km, cut off at 385.5 s with 575.4 kg in
        // orbit (25.4 kg of it propellant left), the orbit 193.4 by 202.0 km. (Before the nose had its wave drag above Mach 1,
        // 24.11.2026: staged at 75.7 km, 572.6 kg, 195.5 by 200.6 km.)
        let full = try flown(1)
        let staging = try #require(full.events.first { $0.name == "separation" }), cutoff = try #require(full.events.first { $0.name == "cutoff" })
        let inOrbit = try #require(full.samples.last).mass, orbit = RocketOrbit(position: full.burnoutPosition, velocity: full.burnoutVelocity)
        #expect(abs(staging.time - 121.56) < 0.1 && abs(staging.altitude - 72_162) < 300 && abs(cutoff.time - 385.52) < 1, "\(staging) \(cutoff)")
        #expect(abs(inOrbit - 575.4) < 3 && abs(orbit.perigeeAltitude - 193_390) < 1000 && abs(orbit.apogeeAltitude - 202_040) < 1000, "\(inOrbit) kg, \(orbit.perigeeAltitude) to \(orbit.apogeeAltitude) m")
    }
}
