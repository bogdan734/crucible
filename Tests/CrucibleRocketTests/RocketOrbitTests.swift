import Foundation
import Testing
import simd
import CrucibleWorld

@testable import CrucibleRocket

/// Orbits: Kepler's elements of a state and back, the speed of a circle, the budget of an ascent, the heat of coming back.
@Suite struct RocketOrbitTests {
    @Test func stateAndElementsRoundTrip() {
        // An ellipse inclined 51.6°, from perigee near 300 km to apogee near 1500 km, met at an arbitrary point: its elements give back
        // its position and velocity.
        let position = SIMD3<Double>(6_500_000, 1_200_000, 2_100_000), velocity = SIMD3<Double>(-1800, 6900, 2600)
        let orbit = RocketOrbit(position: position, velocity: velocity)
        let back = orbit.state()
        #expect(simd_length(back.position - position) < 1e-6 && simd_length(back.velocity - velocity) < 1e-9, "\(back)")
        #expect(orbit.eccentricity > 0 && orbit.eccentricity < 1 && orbit.isBound, "\(orbit)")
    }

    @Test func aCircleHasItsSpeed() {
        // 400 km up at √(μ/r) across the radius: no eccentricity, the radius for its semi-major axis, 92.41 minutes round.
        let radius = WorldGravity.radius + 400_000
        let orbit = RocketOrbit(position: SIMD3(radius, 0, 0), velocity: SIMD3(0, (WorldGravity.parameter / radius).squareRoot(), 0))
        #expect(orbit.eccentricity < 1e-12 && abs(orbit.semiMajorAxis - radius) < 1e-6, "\(orbit)")
        #expect(abs(orbit.period - 2 * .pi * (radius * radius * radius / WorldGravity.parameter).squareRoot()) < 1e-9 && abs(orbit.period / 60 - 92.41) < 0.01)
        #expect(abs(orbit.perigeeAltitude - 400_000) < 1e-6 && abs(orbit.apogeeAltitude - 400_000) < 1e-6)
        // Faster by a tenth the circle opens into an ellipse whose perigee is where it was given.
        let faster = RocketOrbit(position: SIMD3(radius, 0, 0), velocity: SIMD3(0, 1.1 * (WorldGravity.parameter / radius).squareRoot(), 0))
        #expect(abs(faster.perigeeAltitude - 400_000) < 1e-6 && faster.apogeeAltitude > 3_000_000, "\(faster)")
    }

    @Test func heatingGrowsAsTheCubeOfSpeed() {
        // Sutton and Graves at the stagnation point: k √(ρ/r_n) v³, k = 1.7415e-4 for air; 597 kW/m² at 1e-4 kg/m³, 1 m and 7 km/s.
        let slow = RocketEntry.suttonGraves(density: 1e-4, noseRadius: 1, speed: 7000)
        #expect(abs(slow - 1.7415e-4 * 0.01 * 7000 * 7000 * 7000) < 1e-6 && abs(slow / 5.973e5 - 1) < 1e-3, "\(slow)")
        #expect(abs(RocketEntry.suttonGraves(density: 1e-4, noseRadius: 1, speed: 14_000) / slow - 8) < 1e-12)
        #expect(abs(RocketEntry.suttonGraves(density: 1e-4, noseRadius: 4, speed: 7000) / slow - 0.5) < 1e-12)
    }

    @Test func theAscentsBudgetAddsUp() throws {
        // A launcher's powered ascent: its speed at burnout is the ideal Δv less what gravity, the air and steering took, to 0.1 %.
        let launcher = RocketAirframe(nose: .init(shape: .ogive, length: 3, diameter: 1.5), sections: [.tube(length: 12)], fins: [], roughness: 20e-6)
        let flow = 260_000 / (300 * RocketIdeal.standardGravity)
        // No exit area, so the air takes nothing off the thrust and the ideal is Tsiolkovsky's.
        let engine = RocketEngine.steady(thrust: 260_000, massFlow: flow, burnTime: 18_000 / flow, exitArea: 0)
        let stage = RocketStage(
            airframe: launcher, dryMass: 2000, dryCentre: 9, dryInertia: 2000 * 15 * 15 / 12, engine: engine, propellantCentre: 10, nozzle: 15,
            separation: 0, parachute: nil)
        let program = RocketPitchProgram(riseSpeed: 50, kick: 3 * .pi / 180, kickTime: 5, azimuth: .pi / 2)
        let flight = try RocketFlight.fly([stage], launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 0), duration: 205, step: 0.01, guidance: program)
        let budget = flight.budget
        let left = budget.ideal - budget.gravity - budget.aerodynamic - budget.steering
        #expect(abs(left / flight.burnout.speed - 1) < 1e-3, "\(budget), \(flight.burnout.speed)")
        // Tsiolkovsky's ideal for 20 t burnt down to 2 t at 300 s; gravity takes the most, the air some, the kick a little.
        #expect(abs(budget.ideal / RocketIdeal.deltaV(exhaustVelocity: 300 * RocketIdeal.standardGravity, initialMass: 20_000, finalMass: 2000) - 1) < 1e-3)
        #expect(budget.gravity > budget.aerodynamic && budget.aerodynamic > 0 && budget.steering > 0 && budget.steering < 10, "\(budget)")
    }
}
