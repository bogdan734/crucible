import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import CrucibleVehicle
import Foundation
import Testing

@testable import CrucibleAssistant

/// `vehicle_test`: a car driven as a magazine tests one on Project Chrono, built in or of its own numbers, on a surface and a slope;
/// what is wrong with a call is said. Waits for `vendor/chrono/bridge` (scripts/build-vehicle).
@MainActor @Suite(.serialized, .enabled(if: ChronoVehicle.isAvailable(), "vendor/chrono/bridge/crucible_vehicle is not built")) struct VehicleToolsTests {
    private let tools = ToolBox(store: ProjectStore(registry: FlowKinds.registry), presets: ShapePresets.all, library: nil, runner: nil)

    private func call(_ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: "vehicle_test", arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    /// Chrono's sedan as its files have it, the rest guessed: a car of one's own.
    private let sedan: JSONValue = [
        "name": "test sedan", "mass": 1700, "frontShare": 0.55, "centreHeight": 0.55, "wheelbase": 2.776, "frontTrack": 1.596, "rearTrack": 1.596,
        "torque": [[1000, 236.8], [1500, 355.2], [2000, 370], [4500, 370], [5000, 353.3], [6000, 294.4], [6500, 244.6]], "maxRPM": 6500,
        "gears": [3.774, 2.045, 1.276, 0.941, 0.784, 0.667], "finalDrive": 5, "shiftUp": 4500, "shiftDown": 1500, "drive": "rear",
        "tire": ["width": 245, "aspect": 40, "rim": 18, "loadIndex": 97, "friction": 0.8, "rollingResistance": 0.015], "frontBrake": 2000,
        "rearBrake": 2000, "dragCoefficient": 0.3, "frontalArea": 2.2, "sources": ["Chrono's sedan files; the rest guessed for this test"],
    ]

    @Test func aBuiltInCarBrakesAndTurnsAsTheBridgeHasIt() async throws {
        // The E90 from 100 km/h: 39.9 m at about 1 g; round the skidpad 0.91 g.
        let braking = await call(["car": "bmw_e90", "test": "braking", "fromKmh": 100])
        #expect(abs(number(braking["stop"]?["metres"]) - 39.9) < 0.6 && abs(number(braking["stop"]?["g"]) - 0.98) < 0.03, "\(braking)")
        #expect(braking["trust"]?.string?.contains("approximate") == true)
        let skidpad = await call(["car": "bmw_e90", "test": "skidpad"])
        #expect(abs(number(skidpad["skidpad"]?["lateralG"]) - 0.914) < 0.03 && number(skidpad["skidpad"]?["radiusM"]) == 45.72, "\(skidpad)")
    }

    @Test func theBuiltIn335iIsTheCarCheckedAgainstTheMagazines() async throws {
        // The 335i Coupé from its published numbers: 60 mph (96.56 km/h) in 6.0 s (BMW 5.5, MotorWeek 5.3), 70 mph (112.65 km/h) to a stop
        // in 52 m (Car and Driver 48.8), 0.83 g on the skidpad (0.87), and it says where its numbers are from.
        let accelerating = await call(["car": "bmw_335i", "test": "acceleration", "speedsKmh": [96.56]])
        guard case .array(let reached)? = accelerating["reached"], let first = reached.first else {
            Issue.record("no speed reached: \(accelerating)")
            return
        }
        #expect(abs(number(first["seconds"]) - 6.0) < 0.3 && abs(number(accelerating["massKg"]) - 1677) < 5, "\(accelerating)")
        let braking = await call(["car": "bmw_335i", "test": "braking", "fromKmh": 112.65])
        #expect(abs(number(braking["stop"]?["metres"]) - 52.2) < 1.5, "\(braking)")
        let skidpad = await call(["car": "bmw_335i", "test": "skidpad"])
        #expect(abs(number(skidpad["skidpad"]?["lateralG"]) - 0.83) < 0.03, "\(skidpad)")
        #expect(skidpad["trust"]?.string?.contains("Car and Driver") == true && skidpad["trust"]?.string?.contains("published numbers") == true, "\(skidpad)")
    }

    @Test func aCarOfItsOwnRunsOnTheSurfaceAndSlopeAsked() async throws {
        // The sedan to 100 km/h on the level within 6-9 s; braking from 100 on gravel 1.27 times as far as on asphalt; downhill 10 %
        // farther still.
        let accelerating = await call(["car": sedan, "test": "acceleration", "speedsKmh": [100]])
        guard case .array(let reached)? = accelerating["reached"], let first = reached.first else {
            Issue.record("no speed reached: \(accelerating)")
            return
        }
        let time = number(first["seconds"])
        #expect(time > 6 && time < 9 && number(accelerating["massKg"]) > 1650, "\(accelerating)")
        let asphalt = number(await call(["car": sedan, "test": "braking", "fromKmh": 100])["stop"]?["metres"])
        let gravel = number(await call(["car": sedan, "test": "braking", "fromKmh": 100, "surface": "gravel"])["stop"]?["metres"])
        let downhill = number(await call(["car": sedan, "test": "braking", "fromKmh": 100, "surface": "gravel", "slopePercent": -10])["stop"]?["metres"])
        #expect(abs(gravel / asphalt / (0.7 / 0.55) - 1) < 0.06 && downhill > 1.1 * gravel, "\(asphalt) \(gravel) \(downhill)")
    }

    @Test func whatIsWrongIsSaid() async throws {
        #expect(await call(["car": "trabant", "test": "braking", "fromKmh": 100])["error"]?.string?.contains("bmw_335i, bmw_e90, sedan") == true)
        #expect(await call(["car": "bmw_e90", "test": "braking"])["error"]?.string?.contains("fromKmh") == true)
        #expect(await call(["car": "bmw_e90", "test": "braking", "fromKmh": 100, "surface": "lava"])["error"]?.string?.contains("asphalt") == true)
        guard case .object(var broken) = sedan else { return }
        broken["mass"] = nil
        #expect(await call(["car": .object(broken), "test": "acceleration"])["error"]?.string?.contains("mass") == true)
    }
}
