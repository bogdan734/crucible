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
}
