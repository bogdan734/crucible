import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import CrucibleRocket
import CrucibleWorld
import Foundation
import Testing

@testable import CrucibleAssistant

/// `world_conditions` over a place in the project, and the place setting the air an engine breathes and the pad a rocket leaves.
@MainActor @Suite struct WorldToolsTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let tools: ToolBox

    init() throws {
        tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func aPlaceTellsWhatTheWorldIsLikeThere() async throws {
        // With no place the call says how to add one. Kyiv as the kind has it, noon UT on 1 January 2026, calm: the standard's air 179 m
        // up, 13.8 °C; the Sun low in the south, its declination −23°; the field of the World Magnetic Model; gravity 9.81.
        let none = await call("world_conditions", [:])
        #expect(none["error"]?.string?.contains("kind site") == true, "\(none)")
        _ = await call("add_component", ["kind": "site"])
        let result = await call("world_conditions", [:])
        #expect(result["error"] == nil, "\(result)")
        #expect(abs(number(result["air"]?["celsius"]) - (15 - 0.0065 * 179)) < 0.05 && abs(number(result["sun"]?["declinationDeg"]) + 23) < 0.2, "\(result)")
        let sun = number(result["sun"]?["azimuthDeg"]), height = number(result["sun"]?["elevationDeg"])
        #expect((150...210).contains(sun) && (10...20).contains(height) && (40_000...60_000).contains(number(result["magnetic"]?["totalNT"])), "\(result)")
        #expect(abs(number(result["gravityMs2"]) - 9.81) < 0.01 && result["gustSigmaMs"] == nil)
    }

    @Test func thePlaceSetsTheAirAndThePad() async throws {
        // On a hot day at the place the engine breathes air 20 K over the standard's there; given its own temperature it breathes that.
        _ = await call("load_preset", ["preset": "i4-1.8"])
        _ = await call("add_component", ["kind": "site", "values": ["weather": "heat"]])
        let hot = await call("engine_cooling", ["vehicleSpeedKmh": 90, "speeds": [3000]])
        let air = WorldWeather.presets.first { $0.name == "heat" }!.air(at: 179)
        #expect(abs(number(hot["air"]?["celsius"]) - (air.temperature - 273.15)) < 0.05 && abs(number(hot["air"]?["pressureKPa"]) - air.pressure / 1000) < 0.05, "\(hot["air"] ?? "none")")
        // and its 30 % humidity: water as Magnus has it at that heat and pressure.
        let vapour = WorldHumidity.vapourFraction(pressure: air.pressure, temperature: air.temperature, relativeHumidity: 0.3)
        #expect(abs(number(hot["air"]?["vapourPercent"]) - vapour * 100) < 0.01, "\(hot["air"] ?? "none")")
        let given = await call("engine_cooling", ["vehicleSpeedKmh": 90, "ambientC": 10, "speeds": [3000]])
        #expect(abs(number(given["air"]?["celsius"]) - 10) < 1e-9)
        // A rocket flown in the project leaves from the place, on the turning Earth: a little higher than from the still sphere at sea
        // level in the standard's air, the hot thin air and the spin both helping it.
        _ = await call("load_preset", ["preset": "model-c6"])
        let fromPlace = await call("rocket_flight", ["launch": ["railM": 1]])
        #expect(fromPlace["earth"]?.string?.contains("WGS 84") == true, "\(fromPlace)")
        // It is the flight from Kyiv's pad on the turning WGS 84 Earth in the hot day's air and its 2 m/s from the west, to the answer's
        // four figures.
        let heat = WorldWeather.presets.first { $0.name == "heat" }!, degree = Double.pi / 180
        let vehicle = try RocketKinds.vehicle(of: "rocket1", in: store.graph, registry: store.registry)
        let direct = try RocketFlight.fly(
            [vehicle.stage],
            launch: RocketLaunch(
                altitude: 179, elevation: .pi / 2, azimuth: .pi / 2, railLength: 1, wind: heat.wind, earth: .wgs84(latitude: 50.45 * degree, longitude: 30.52 * degree),
                atmosphere: .offset(temperature: 20, seaLevelPressure: 101_000)),
            duration: 1800)
        #expect(abs(number(fromPlace["apogeeM"]) / direct.apogee - 1) < 1e-3, "\(fromPlace["apogeeM"] ?? "none") against \(direct.apogee)")
        let site = try #require(store.graph.components.values.first { $0.kind == "site" })
        _ = try store.apply(.remove(site.id), origin: .user)
        let fromSphere = await call("rocket_flight", ["launch": ["railM": 1]])
        let (placed, still) = (number(fromPlace["apogeeM"]), number(fromSphere["apogeeM"]))
        #expect(placed > still && placed < still * 1.05 && fromSphere["earth"]?.string?.contains("sphere") == true, "\(placed) m against \(still)")
    }

    @Test func aGustyPlaceGustsTheFlight() async throws {
        // On a windy day at the place the flight goes through its moderate gusts, one draw a seed: two seeds, two apogees.
        _ = await call("load_preset", ["preset": "model-c6"])
        _ = await call("add_component", ["kind": "site", "values": ["weather": "windy"]])
        let first = await call("rocket_flight", ["launch": ["railM": 1, "gustSeed": 1]]), second = await call("rocket_flight", ["launch": ["railM": 1, "gustSeed": 2]])
        #expect(first["gusts"]?.string?.contains("seed 1") == true && number(first["apogeeM"]) != number(second["apogeeM"]), "\(first["apogeeM"] ?? "none"), \(second["apogeeM"] ?? "none")")
    }
}
