import Foundation
import Testing
import simd
import CrucibleWorld

@testable import CrucibleRocket

/// The flight: six degrees of freedom with the mass burning away, thrust, Barrowman's aerodynamics, gravity, wind, rail, stages and a
/// parachute.
@Suite struct RocketFlightTests {
    /// The model airframe of the airframe tests: 25 mm, 370 mm long, three fins.
    private let model = RocketAirframe(
        nose: .init(shape: .ogive, length: 0.07, diameter: 0.025), sections: [.tube(length: 0.3)],
        fins: [.init(count: 3, rootChord: 0.05, tipChord: 0.025, span: 0.04, sweep: 0.025, position: 0.32, thickness: 0.002)], roughness: 20e-6)

    /// A stage of `dry` kg burning `engine`, its mass at `centre` m from the nose and its propellant at `propellant` m.
    private func stage(_ airframe: RocketAirframe, dry: Double, centre: Double, engine: RocketEngine?, propellant: Double, parachute: RocketParachute? = nil) -> RocketStage {
        RocketStage(
            airframe: airframe, dryMass: dry, dryCentre: centre, dryInertia: dry * airframe.length * airframe.length / 12, engine: engine,
            propellantCentre: propellant, nozzle: airframe.length, separation: 0, parachute: parachute)
    }

    @Test func aBurnInVacuumGivesTsiolkovsky() throws {
        // 10 kN for 100 s at 3.4 kg/s, 100 kg dry: 2941 ln(440/100) m/s, a million kilometres out where neither air nor gravity counts.
        let engine = RocketEngine.steady(thrust: 10_000, massFlow: 3.4, burnTime: 100, exitArea: 0)
        let vehicle = [stage(model, dry: 100, centre: 0.2, engine: engine, propellant: 0.2)]
        let flight = try RocketFlight.fly(vehicle, launch: RocketLaunch(altitude: 1e9, elevation: .pi / 2, railLength: 0), duration: 101)
        let wanted = RocketIdeal.deltaV(exhaustVelocity: 10_000 / 3.4, initialMass: 440, finalMass: 100)
        #expect(abs(flight.burnout.speed / wanted - 1) < 5e-3, "\(flight.burnout.speed) against \(wanted)")
    }

    @Test func stagesSeparateAndTheUpperStageLightsAfter() throws {
        // Two stages in vacuum: the first lifts the second as payload, drops, and the second lights; the speeds add as Tsiolkovsky's.
        let (lower, upper) = (RocketEngine.steady(thrust: 20_000, massFlow: 7, burnTime: 50, exitArea: 0), RocketEngine.steady(thrust: 5000, massFlow: 1.6, burnTime: 50, exitArea: 0))
        let vehicle = [stage(model, dry: 60, centre: 0.3, engine: lower, propellant: 0.3), stage(model, dry: 20, centre: 0.1, engine: upper, propellant: 0.1)]
        let flight = try RocketFlight.fly(vehicle, launch: RocketLaunch(altitude: 1e9, elevation: .pi / 2, railLength: 0), duration: 101)
        let first = RocketIdeal.deltaV(exhaustVelocity: 20_000 / 7.0, initialMass: 60 + 350 + 20 + 80, finalMass: 60 + 20 + 80)
        let second = RocketIdeal.deltaV(exhaustVelocity: 5000 / 1.6, initialMass: 100, finalMass: 20)
        #expect(abs(flight.burnout.speed / (first + second) - 1) < 5e-3, "\(flight.burnout.speed) against \(first + second)")
        #expect(flight.events.map(\.name) == ["liftoff", "burnout", "separation", "burnout"], "\(flight.events)")
        // Dropped the moment it burns out, and the upper stage burns for its own 50 s from there.
        #expect(flight.events[2].time == flight.events[1].time && abs(flight.events[3].time - flight.events[2].time - 50) < 1e-9, "\(flight.events)")
    }

    /// A model rocket of 60 g dry on 12 g of propellant giving 15 N for 1.2 s, off a 1 m rail straight up.
    private func modelFlight(wind: WorldWind?, parachute: RocketParachute? = nil, duration: Double = 60) throws -> RocketFlight.Result {
        let engine = RocketEngine.steady(thrust: 15, massFlow: 0.01, burnTime: 1.2, exitArea: 0)
        let vehicle = [stage(model, dry: 0.06, centre: 0.2, engine: engine, propellant: 0.33, parachute: parachute)]
        return try RocketFlight.fly(vehicle, launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 1, wind: wind), duration: duration)
    }

    @Test func aStableRocketTurnsIntoTheWind() throws {
        // A wind from the west blows the air east; the rocket's nose turns into the air coming at it, so it climbs away west, upwind.
        // Without wind it climbs straight and comes down where it rose.
        let windy = try modelFlight(wind: WorldWind(speed10: 5, from: 270 * .pi / 180, exponent: 1.0 / 7))
        let still = try modelFlight(wind: nil)
        #expect(windy.apogeePosition.x < -1 && abs(still.apogeePosition.x) < 1e-6 && abs(still.apogeePosition.y) < 1e-6, "\(windy.apogeePosition), \(still.apogeePosition)")
        #expect(windy.apogee < still.apogee && still.apogee > 50 && still.railExitSpeed > 5, "\(windy.apogee), \(still.apogee), \(still.railExitSpeed)")
    }

    @Test func straightUpItFliesAsItsOneDimensionalBalance() throws {
        // With no wind it climbs along its axis: m dv/dt = T − ½ρv²A C_D − m g with the mass burning away, integrated here on its own by
        // small midpoint steps; the apogees agree within 0.1 %.
        let flight = try modelFlight(wind: nil)
        let (drag, area, dt) = (model.dragModel(), model.referenceArea, 1e-4)
        func acceleration(_ time: Double, _ height: Double, _ speed: Double) -> Double {
            let air = WorldAtmosphere.standard.at(height), burning = time < 1.2
            let resist = 0.5 * air.density * speed * abs(speed) * area * drag.coefficient(speed: abs(speed), air: air)
            return ((burning ? 15 : 0) - resist) / (0.072 - 0.01 * min(time, 1.2)) - WorldGravity.at(altitude: height)
        }
        var (time, height, speed) = (0.0, 0.0, 0.0)
        while time < 1.2 || speed > 0 {
            let half = acceleration(time, height, speed)
            let middle = speed + half * dt / 2
            (height, speed, time) = (height + middle * dt, speed + acceleration(time + dt / 2, height + speed * dt / 2, middle) * dt, time + dt)
        }
        #expect(abs(flight.apogee / height - 1) < 1e-3, "\(flight.apogee) against \(height)")
    }

    @Test func theAirPressesOnTheNozzlesExit() throws {
        // A nozzle of 0.5 cm² at sea level gives 15 − 101 325 · 5e-5 = 9.93 N, the air's pressure at its height less as it climbs.
        let engine = RocketEngine.steady(thrust: 15, massFlow: 0.01, burnTime: 1.2, exitArea: 5e-5)
        let flight = try RocketFlight.fly([stage(model, dry: 0.06, centre: 0.2, engine: engine, propellant: 0.33)], launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 1), duration: 2)
        let early = try #require(flight.samples.first { $0.time > 0.2 })
        #expect(abs(early.thrust - (15 - WorldAtmosphere.standard.at(early.altitude).pressure * 5e-5)) < 1e-9, "\(early.thrust)")
    }

    @Test func launchedAtAnAngleItFollowsItsPath() throws {
        // Off a rail tilted 10° east, gravity bends the path over; a stable rocket turns with it, its angle of attack held under 2°
        // from 30 m/s to the top, and the path's angle above the horizon falls all the way.
        let engine = RocketEngine.steady(thrust: 15, massFlow: 0.01, burnTime: 1.2, exitArea: 0)
        let vehicle = [stage(model, dry: 0.06, centre: 0.2, engine: engine, propellant: 0.33)]
        let flight = try RocketFlight.fly(vehicle, launch: RocketLaunch(altitude: 0, elevation: 80 * .pi / 180, azimuth: .pi / 2, railLength: 1), duration: 30)
        let climbing = flight.samples.filter { $0.speed > 30 && $0.time < flight.apogeeTime - 0.5 }
        #expect(climbing.count > 50 && climbing.allSatisfy { $0.angleOfAttack < 2 * .pi / 180 }, "\(climbing.count) samples, \(climbing.map(\.angleOfAttack).max() ?? 0)")
        let path = zip(flight.samples, flight.samples.dropFirst()).filter { $0.1.time < flight.apogeeTime }.map { pair in
            atan2(pair.1.position.z - pair.0.position.z, pair.1.position.x - pair.0.position.x)
        }
        #expect(zip(path, path.dropFirst()).allSatisfy { $0.1 <= $0.0 + 1e-9 } && flight.apogeePosition.x > 10, "\(flight.apogeePosition)")
    }

    @Test func aBodyTurningSteadilyTurnsItsAxisByTheAngle() {
        // At 0.5 rad/s about its own z for 2 s, by the same fourth-order steps, the axis has turned 1 rad toward its y.
        var attitude = simd_quatd(angle: 0, axis: SIMD3(0, 0, 1)).vector
        let rate = SIMD3<Double>(0, 0, 0.5), dt = 1e-3
        for _ in 0..<2000 {
            let k1 = RocketFlight.attitudeRate(attitude, rate: rate), k2 = RocketFlight.attitudeRate(attitude + k1 * (dt / 2), rate: rate)
            let k3 = RocketFlight.attitudeRate(attitude + k2 * (dt / 2), rate: rate), k4 = RocketFlight.attitudeRate(attitude + k3 * dt, rate: rate)
            let middle: SIMD4<Double> = k2 + k3, sum: SIMD4<Double> = k1 + middle * 2 + k4
            attitude = simd_normalize(attitude + sum * (dt / 6))
        }
        let axis = simd_quatd(vector: attitude).act(SIMD3(1, 0, 0))
        #expect(abs(axis.x - cos(1)) < 1e-9 && abs(axis.y - sin(1)) < 1e-9, "\(axis)")
    }

    @Test func theNormalForcePushesAgainstTheSidewaysMotion() {
        // Moving at 100 m/s at 5° to its axis, sideways toward +y: q A C_Nα sin 5° toward −y.
        let relative = SIMD3(100 * cos(5 * Double.pi / 180), 100 * sin(5 * Double.pi / 180), 0)
        let found = RocketFlight.normalForce(relative: relative, axis: SIMD3(1, 0, 0), dynamic: 6125, area: 4.9e-4, slope: 17)
        #expect(abs(found.force.y + 6125 * 4.9e-4 * 17 * sin(5 * Double.pi / 180)) < 1e-12 && found.force.x == 0 && abs(found.attack - 5 * .pi / 180) < 1e-12, "\(found)")
    }

    @Test func aGravityTurnFollowsTheVelocity() throws {
        // A launcher of 20 t, 260 kN at 300 s, straight up to 50 m/s, tipped 3° east over 5 s: from then on its axis lies along its
        // velocity through the air, and gravity bends the path over, its angle above the pad's horizon falling all the way to burnout.
        let launcher = RocketAirframe(nose: .init(shape: .ogive, length: 3, diameter: 1.5), sections: [.tube(length: 12)], fins: [], roughness: 20e-6)
        let flow = 260_000 / (300 * RocketIdeal.standardGravity)
        let engine = RocketEngine.steady(thrust: 260_000, massFlow: flow, burnTime: 18_000 / flow, exitArea: 0.5)
        let vehicle = [stage(launcher, dry: 2000, centre: 9, engine: engine, propellant: 10)]
        let program = RocketPitchProgram(riseSpeed: 50, kick: 3 * .pi / 180, kickTime: 5, azimuth: .pi / 2)
        let flight = try RocketFlight.fly(vehicle, launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 0), duration: 205, step: 0.01, guidance: program)
        let kicked = try #require(flight.samples.first { $0.speed >= 50 }).time
        // Below the rise speed it climbs straight up.
        #expect(flight.samples.filter { $0.speed < 45 }.allSatisfy { abs($0.position.x) < 1e-6 && abs($0.position.y) < 1e-6 })
        let turning = flight.samples.filter { $0.time > kicked + 5.1 && $0.time < flight.burnout.time }
        #expect(turning.count > 100 && turning.allSatisfy { $0.angleOfAttack < 1e-9 }, "\(turning.map(\.angleOfAttack).max() ?? 0)")
        let path = zip(turning, turning.dropFirst()).map { atan2($0.1.position.z - $0.0.position.z, $0.1.position.x - $0.0.position.x) }
        #expect(zip(path, path.dropFirst()).allSatisfy { $0.1 <= $0.0 + 1e-9 } && path.last! < 60 * .pi / 180 && turning.last!.position.x > 1000, "\(path.first!), \(path.last!)")
    }

    @Test func anEngineBurnsTheMassUnderItsFlow() {
        // A flow falling straight from 2 to 1 kg/s over 10 s burns 15 kg, 1.95 kg of it in the first second.
        let engine = RocketEngine(times: [0, 10], vacuumThrust: [100, 50], massFlow: [2, 1], exitArea: 0)
        #expect(abs(engine.propellantMass - 15) < 1e-12 && abs(engine.burnt(by: 1) - 1.95) < 1e-12 && engine.at(5) == (75, 1.5) && engine.at(11) == (0, 0))
    }

    @Test func aCoastInVacuumKeepsItsEnergy() throws {
        // Fired straight up from 300 km, above the air: after burnout v²/2 − μ/r stays what it was, step after step, to apogee.
        let engine = RocketEngine.steady(thrust: 2000, massFlow: 1, burnTime: 20, exitArea: 0)
        let vehicle = [stage(model, dry: 50, centre: 0.2, engine: engine, propellant: 0.2)]
        let flight = try RocketFlight.fly(vehicle, launch: RocketLaunch(altitude: 300_000, elevation: .pi / 2, railLength: 0), duration: 400)
        let coast = flight.samples.filter { $0.time > 21 && $0.time < flight.apogeeTime }
        let energies = coast.map { $0.speed * $0.speed / 2 - WorldGravity.parameter / (WorldGravity.radius + $0.altitude) }
        #expect(coast.count > 100 && (energies.max()! - energies.min()!) < 1e-7 * abs(energies[0]), "\(energies.first!), \(energies.last!)")
    }

    @Test func aParachuteBringsItDownAtItsTerminalSpeed() throws {
        // A chute of 0.1 m² and drag coefficient 0.8 opened a second after apogee: near the ground the rocket falls at √(2mg/(ρ C A)).
        let flight = try modelFlight(wind: nil, parachute: RocketParachute(area: 0.1, dragCoefficient: 0.8, delay: 1), duration: 900)
        let low = try #require(flight.samples.last { $0.altitude > 5 && $0.altitude < 15 })
        let air = WorldAtmosphere.standard.at(low.altitude)
        let terminal = (2 * 0.06 * WorldGravity.at(altitude: low.altitude) / (air.density * 0.8 * 0.1)).squareRoot()
        #expect(abs(low.speed / terminal - 1) < 0.01 && flight.events.map(\.name).contains("parachute"), "\(low.speed) against \(terminal)")
        #expect(flight.landing > flight.apogeeTime && abs(flight.samples.last!.altitude) < 1e-6, "\(flight.landing), \(flight.samples.last!.altitude)")
    }

    @Test func aRocketThatCannotLiftItsWeightStaysOnThePad() throws {
        // 0.5 N cannot lift 72 g.
        let engine = RocketEngine.steady(thrust: 0.5, massFlow: 0.01, burnTime: 1.2, exitArea: 0)
        let flight = try RocketFlight.fly([stage(model, dry: 0.06, centre: 0.2, engine: engine, propellant: 0.33)], launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 1), duration: 5)
        #expect(flight.apogee == 0 && !flight.events.map(\.name).contains("liftoff"), "\(flight.events)")
    }

    @Test func aBurntOutEnginePushesNoMore() throws {
        // A kick of 10 kN for 10 ms on a kilogram 200 km up, where there is no air to speak of: off at (10 000 − g) × 0.01 m/s and up to
        // v² / 2g, within 0.2 %. The step after burnout starts where the curve still holds its last thrust, and must not take it.
        let kick = RocketEngine.steady(thrust: 10_000, massFlow: 0, burnTime: 0.01, exitArea: 0)
        let flight = try RocketFlight.fly([stage(model, dry: 1, centre: 0.2, engine: kick, propellant: 0.33)], launch: RocketLaunch(altitude: 200_000, elevation: .pi / 2, railLength: 0), duration: 30)
        let g = WorldGravity.at(altitude: 200_000), speed = flight.burnout.speed
        #expect(abs(speed - (10_000 - g) * 0.01) < 0.01 && abs(flight.apogee / (speed * speed / (2 * g)) - 1) < 2e-3, "\(speed) m/s, \(flight.apogee) m")
    }

    @Test func aRocketBurntOutOnItsRailSlowsAsInTheOpen() throws {
        // Burnt out 11 m up a 50 m rail standing straight, with no air to speak of 200 km up, it slows on the rail as it would in the open:
        // the same apogee as off no rail, within 1e-6.
        let kick = RocketEngine.steady(thrust: 100, massFlow: 0, burnTime: 0.5, exitArea: 0)
        func apogee(_ rail: Double) throws -> Double {
            try RocketFlight.fly([stage(model, dry: 1, centre: 0.2, engine: kick, propellant: 0.33)], launch: RocketLaunch(altitude: 200_000, elevation: .pi / 2, railLength: rail), duration: 30).apogee
        }
        let (long, none) = (try apogee(50), try apogee(0))
        #expect(abs(long / none - 1) < 1e-6 && none > 100, "\(long) m against \(none)")
    }

    @Test func aThrustRisingFromNothingLiftsOffWithoutLanding() throws {
        // A curve from 0 N at ignition, as a RASP file has it: in the step its thrust first beats the weight the rocket moves less than a
        // nanometre, below what a position at the Earth's radius resolves, and that is no landing.
        let engine = RocketEngine(times: [0, 0.5, 1], vacuumThrust: [0, 20, 0], massFlow: [0, 0.024, 0], exitArea: 0)
        let flight = try RocketFlight.fly([stage(model, dry: 0.06, centre: 0.2, engine: engine, propellant: 0.33)], launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 1), duration: 60)
        #expect(flight.apogee > 50 && flight.landing > flight.apogeeTime && flight.samples.allSatisfy { $0.altitude.isFinite }, "\(flight.events)")
    }
}
