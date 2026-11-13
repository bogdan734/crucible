import CrucibleCore
import CrucibleWorld
import Foundation
import Testing

@testable import CrucibleRocket

/// Crucible's rockets against OpenRocket 22.02, a second program and not a measurement: the numbers it gave for the same airframes, masses
/// and motors, kept in `Validation/refs/openrocket.json` by `Validation/openrocket/OpenRocketRuler.java`.
@Suite struct RocketOpenRocketTests {
    private struct Reference: Decodable {
        struct Drag: Decodable {
            var speedMs: Double
            var cd: Double
        }

        struct Rocket: Decodable {
            var id: String
            var centreOfPressureMm: Double
            var normalForceSlope: Double
            var drag: [Drag]
            var apogeeM: Double?
        }

        var rockets: [Rocket]
    }

    private func reference() throws -> [String: Reference.Rocket] {
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/openrocket.json")
        let rockets = try JSONDecoder().decode(Reference.self, from: Data(contentsOf: url)).rockets
        return Dictionary(uniqueKeysWithValues: rockets.map { ($0.id, $0) })
    }

    /// The presets as stages, by the kind's own reading of them.
    private func vehicle(_ id: String) throws -> RocketKinds.Vehicle {
        var registry = ComponentRegistry()
        try RocketKinds.register(in: &registry)
        let preset = try #require(RocketPresets.all.first { $0.id == id })
        let graph = try ModelGraph().applying(.add(preset.component(id: "rocket1", parent: nil)), registry: registry).graph
        return try RocketKinds.vehicle(of: "rocket1", in: graph, registry: registry)
    }

    /// The airframe of the airframe tests, 25 mm and 370 mm long with three fins, on a nose of `shape`; or a preset's.
    private func airframe(_ id: String) throws -> RocketAirframe {
        let shapes: [String: RocketAirframe.NoseShape] = ["airframe-ogive": .ogive, "airframe-cone": .cone, "airframe-parabola": .parabola]
        guard let shape = shapes[id] else { return try vehicle(id).stage.airframe }
        return RocketAirframe(
            nose: .init(shape: shape, length: 0.07, diameter: 0.025), sections: [.tube(length: 0.3)],
            fins: [.init(count: 3, rootChord: 0.05, tipChord: 0.025, span: 0.04, sweep: 0.025, position: 0.32, thickness: 0.002)], roughness: 20e-6)
    }

    private static let ids = ["airframe-ogive", "airframe-cone", "airframe-parabola", "model-c6", "hpr-h128"]

    @Test(arguments: ids)
    func theCentreOfPressureIsOpenRockets(_ id: String) throws {
        // Barrowman's both ways: the centre within 0.05 calibers (within 0.9 mm, 0.02 calibers, when this was written), the normal force
        // slope within 2 % (1.3 % less: OpenRocket's fins carry its compressibility at Mach 0.3).
        let stated = try #require(try reference()[id]), frame = try airframe(id)
        #expect(abs(frame.centreOfPressure * 1000 - stated.centreOfPressureMm) / (frame.nose.diameter * 1000) < 0.05, "\(id): \(frame.centreOfPressure * 1000) mm against \(stated.centreOfPressureMm)")
        #expect(abs(frame.normalForceSlope / stated.normalForceSlope - 1) < 0.02, "\(id): \(frame.normalForceSlope) against \(stated.normalForceSlope)")
    }

    @Test(arguments: ids)
    func theDragIsOpenRockets(_ id: String) throws {
        // The build-up of friction, base and pressure, at 20 to 240 m/s in the standard air at sea level, within 2 % (0.7 % when this was
        // written).
        let stated = try #require(try reference()[id]), frame = try airframe(id), air = WorldAtmosphere.standard.at(0)
        for point in stated.drag {
            let drag = frame.drag(speed: point.speedMs, air: air)
            #expect(abs(drag / point.cd - 1) < 0.02, "\(id) at \(point.speedMs) m/s: \(drag) against \(point.cd)")
        }
    }

    @Test(arguments: ["model-c6", "hpr-h128"])
    func thePresetsReachOpenRocketsApogee(_ id: String) throws {
        // Straight up from a 1.5 m rail in still air, the motor's RASP curve the same in both: the apogee within 2 % (272.3 m against
        // 273.1 and 848.7 against 852.0 when this was written; the plan's gate for flights is 10 %).
        let stated = try #require(try reference()[id]?.apogeeM), vehicle = try vehicle(id)
        let flight = try RocketFlight.fly([vehicle.stage], launch: RocketLaunch(altitude: 0, elevation: .pi / 2, railLength: 1.5), duration: 900)
        #expect(abs(flight.apogee / stated - 1) < 0.02, "\(id): \(flight.apogee) m against \(stated)")
    }
}
