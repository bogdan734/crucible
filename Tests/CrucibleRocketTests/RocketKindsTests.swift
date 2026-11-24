import CrucibleCore
import Foundation
import Testing

@testable import CrucibleRocket

/// The rocket as a component of the model: its values make the stage that flies, what cannot fly is refused, and the presets fly.
@Suite struct RocketKindsTests {
    private func registry() throws -> ComponentRegistry {
        var registry = ComponentRegistry()
        try RocketKinds.register(in: &registry)
        return registry
    }

    private func vehicle(_ values: [ParamKey: ParamValue]) throws -> RocketKinds.Vehicle {
        let registry = try registry()
        let graph = try ModelGraph().applying(.add(Component(id: "rocket1", kind: "rocket", name: "R", values: values)), registry: registry).graph
        return try RocketKinds.vehicle(of: "rocket1", in: graph, registry: registry)
    }

    @Test func aRocketKeepsTheWaveDragARunFound() throws {
        // The words "1.5 0.11; 2 0.10" are the drag at Mach 1.5 and 2 and reach the airframe; no words, no table, and the cone's
        // stands in. Mach numbers that do not rise, one at or under 1, or words that are no numbers are refused.
        let points = [RocketAirframe.WavePoint(mach: 1.5, coefficient: 0.11), .init(mach: 2, coefficient: 0.1)]
        #expect(try RocketKinds.wavePoints("1.5 0.11; 2 0.10") == points && (try RocketKinds.wavePoints("")) == nil && (try RocketKinds.wavePoints("  ")) == nil)
        #expect(RocketKinds.waveText(points) == "1.5 0.11; 2 0.1" && RocketKinds.waveText([.init(mach: 3, coefficient: 0.091416917)]) == "3 0.09142")
        #expect(try vehicle(["waveDrag": .text("1.5 0.11; 2 0.10")]).stage.airframe.waveDrag == points && (try vehicle([:]).stage.airframe.waveDrag) == nil)
        for words in ["2 0.1; 1.5 0.2", "2 0.1; 2 0.2", "1 0.1", "0.9 0.1; 2 0.1", "fast 0.1", "2", "2 0.1 0.2"] {
            #expect(throws: RocketKinds.Problem("waveDrag is pairs of a Mach number above 1 and a coefficient, the Mach numbers rising, as \"1.5 0.11; 2 0.10\": \(words)")) {
                try vehicle(["waveDrag": .text(words)])
            }
        }
    }

    @Test func aRocketComponentFliesAsItsParts() throws {
        // The kind's own rocket on a D12: a 25 mm body, a 70 mm ogive and 300 mm of tube, three fins of 50 and 25 mm chord, 40 mm span
        // and 25 mm of sweep at the tail, 40 g without its motor at 200 mm, and a parachute of 0.1 m².
        let vehicle = try vehicle(["motor": .choice("D12")])
        let stage = vehicle.stage
        #expect(stage.airframe.nose == .init(shape: .ogive, length: 0.07, diameter: 0.025) && stage.airframe.sections == [.tube(length: 0.3)])
        let fins = try #require(stage.airframe.fins.first)
        #expect(fins.count == 3 && fins.rootChord == 0.05 && fins.tipChord == 0.025 && fins.span == 0.04 && fins.sweep == 0.025)
        #expect(abs(fins.position - 0.32) < 1e-12 && fins.thickness == 0.002 && stage.airframe.roughness == 20e-6, "\(fins)")
        // The motor sits flush with the tail: its case joins the dry mass at its middle, 35 mm ahead of the end, where its propellant is.
        let motor = try #require(RocketMotorCatalog.named("D12"))
        let casing = motor.totalMass - motor.propellantMass
        #expect(abs(stage.dryMass - (0.04 + casing)) < 1e-15 && abs(stage.dryCentre - (0.04 * 0.2 + casing * 0.335) / (0.04 + casing)) < 1e-12)
        #expect(stage.engine == motor.engine && abs(stage.propellantCentre - 0.335) < 1e-12 && abs(stage.nozzle - 0.37) < 1e-12)
        #expect(stage.parachute == RocketParachute(area: 0.1, dragCoefficient: 0.8, delay: 1) && vehicle.motor == motor)
        // At liftoff the propellant pulls the centre of mass back toward the motor.
        let wet = (stage.dryMass * stage.dryCentre + motor.propellantMass * 0.335) / (stage.dryMass + motor.propellantMass)
        #expect(abs(vehicle.wetCentre - wet) < 1e-12 && vehicle.wetCentre > stage.dryCentre)
        // Without fins it is a body alone; without a parachute it falls.
        let bare = try self.vehicle(["finCount": .integer(0), "parachuteArea": .number(0)])
        #expect(bare.stage.airframe.fins.isEmpty && bare.stage.parachute == nil)
    }

    @Test func whatCannotFlyIsRefused() throws {
        // Five fins (Barrowman's interference holds for three, four and six), a 38 mm motor in a 25 mm body, a component of another
        // kind or none at all.
        #expect(throws: RocketKinds.Problem.self) { try vehicle(["finCount": .integer(5)]) }
        #expect(throws: RocketKinds.Problem.self) { try vehicle(["motor": .choice("I284W")]) }
        let registry = try registry()
        #expect(throws: RocketKinds.Problem.self) { try RocketKinds.vehicle(of: "nothing", in: ModelGraph(), registry: registry) }
    }

    @Test(arguments: [("model-c6", 272.3), ("hpr-h128", 848.7)])
    func aPresetIsStableAndComesDownSlowly(_ id: String, _ apogee: Double) throws {
        // At liftoff the centre of pressure lies one to three calibers behind the centre of mass (2.1 and 2.6 when this was written);
        // straight up from a 1.5 m rail it climbs to its apogee as computed (OpenRocket's are 273.1 and 852.0: RocketOpenRocketTests),
        // and comes down under its parachute slower than 7 m/s (3.8 and 4.9).
        #expect(RocketPresets.all.map(\.id) == ["model-c6", "hpr-h128"])
        let preset = try #require(RocketPresets.all.first { $0.id == id })
        let registry = try registry()
        let graph = try ModelGraph().applying(.add(preset.component(id: "rocket1", parent: nil)), registry: registry).graph
        let vehicle = try RocketKinds.vehicle(of: "rocket1", in: graph, registry: registry)
        let margin = vehicle.stage.airframe.stabilityMargin(centreOfMass: vehicle.wetCentre)
        #expect((1...3).contains(margin), "\(id): \(margin) calibers")
        let flight = try RocketFlight.fly([vehicle.stage], launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 1.5), duration: 900)
        let landing = try #require(flight.samples.last)
        #expect(abs(flight.apogee / apogee - 1) < 0.01 && landing.speed < 7, "\(id): apogee \(flight.apogee) m, landing at \(landing.speed) m/s")
    }
}
