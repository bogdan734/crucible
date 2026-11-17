import CrucibleChem
import CrucibleCore
import CrucibleEngine
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

/// `engine_bench` and `fuel_properties` over a project, and the engine presets of `load_preset`; no FreeCAD.
@MainActor @Suite struct EngineToolsTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let tools: ToolBox

    init() throws {
        tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> ToolOutcome {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID())
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func aPresetEngineRunsOnTheBenchAndAnswersItsPeaks() async throws {
        let added = await call("load_preset", ["preset": "i4-1.8"])
        #expect(added.result["root"]?.string == "engine1" && added.result["source"]?.string?.contains("service manual") == true, "\(added.result)")
        let result = await call("engine_bench", [:]).result
        #expect(result["error"] == nil, "\(result)")
        // The class of Toyota's 2ZR-FE: 174 N·m and 98 kW by its passport, within 10 % on the bench.
        #expect(abs(number(result["peaks"]?["torqueNm"]) / 174 - 1) < 0.1 && abs(number(result["peaks"]?["powerKW"]) / 98 - 1) < 0.1, "\(result["peaks"] ?? "none")")
        guard case .array(let points)? = result["points"], points.count == 25 else {
            Issue.record("no points: \(result)")
            return
        }
        #expect(number(points[0]["rpm"]) == 1000 && number(points[24]["rpm"]) == 6500 && number(points[10]["bsfcGkWh"]) > 200, "\(points[10])")
        #expect(result["fuel"]?["name"]?.string == "95" && abs(number(result["fuel"]?["airFuelRatio"]) - 14.57) < 0.01, "\(result["fuel"] ?? "none")")
        #expect(number(result["balance"]?["secondaryForceN"]) > 0 && number(result["balance"]?["primaryForceN"]) < 1e-6, "\(result["balance"] ?? "none")")
        #expect(result["firingIntervalsDeg"] == [180, 180, 180, 180] && result["engine"]?["layout"]?.string == "inline", "\(result)")
        // What the cycle hands to the parts, the coolant it is kept by, and what the fuel does that is not computed.
        let loads = result["partLoads"]
        #expect((4...9).contains(number(loads?["peakCylinderPressureMPa"])) && loads?["pistonCrown"]?.string?.contains("cycle {ratio: 0}") == true, "\(loads ?? "none")")
        #expect((150...700).contains(number(loads?["gasSide"]?["coefficientWm2K"])) && loads?["cadHeat"]?.string?.hasPrefix("cad_heat with air") == true, "\(loads ?? "none")")
        let coolant = result["coolant"]
        #expect(number(coolant?["freezesCelsius"]) == -33.8 && number(coolant?["boilsCelsius"]) == 107.2 && (100...250).contains(number(coolant?["wallCelsius"])), "\(coolant ?? "none")")
        #expect(result["flagged"] == ["knock breaks ring lands and erodes pistons: the bench keeps the spark back from it, and what an engine run into it suffers is not counted"], "\(result["flagged"] ?? "none")")
        #expect(result["knock"]?.string?.hasPrefix("knock on 95 puts the spark back from best torque at") == true, "\(result["knock"] ?? "none")")
    }

    @Test func anotherFuelIsSetOnTheEngineAndTheBenchSaysWhatChanged() async throws {
        _ = await call("load_preset", ["preset": "i4-1.8"])
        let petrol = await call("engine_bench", ["speeds": [3000]]).result
        guard case .array(let points)? = petrol["points"], points.count == 1, points[0]["rpm"] == 3000 else {
            Issue.record("the speeds asked are the ones run: \(petrol)")
            return
        }
        _ = await call("set_parameter", ["component": "engine1", "key": "fuel", "value": "CNG"])
        let gas = await call("engine_bench", ["speeds": [3000]]).result
        // Methane through the port takes the place of a tenth of the air.
        #expect(number(gas["fuel"]?["displacedAirPercent"]) > 9 && number(gas["peaks"]?["torqueNm"]) < 0.93 * number(petrol["peaks"]?["torqueNm"]), "\(gas)")
        _ = await call("set_parameter", ["component": "engine1", "key": "delivery", "value": "direct"])
        let direct = await call("engine_bench", ["speeds": [3000]]).result
        #expect(number(direct["peaks"]?["torqueNm"]) > number(gas["peaks"]?["torqueNm"]) && direct["engine"]?["delivery"]?.string == "direct", "\(direct)")
    }

    @Test func aChargedEngineAnswersItsBoostAndADieselItsIgnition() async throws {
        _ = await call("load_preset", ["preset": "i4-2.0-tsi"])
        let petrol = await call("engine_bench", ["speeds": [1000, 3000, 6200]]).result
        guard case .array(let rows)? = petrol["points"], rows.count == 3 else {
            Issue.record("no points: \(petrol)")
            return
        }
        // Short of its boost at 1000 rpm, holding it at 3000 with the wastegate open, choked at 6200.
        #expect(number(rows[0]["boostBar"]) < 2 && abs(number(rows[1]["boostBar"]) - 2.15) < 0.01 && number(rows[2]["boostBar"]) < 2.1, "\(rows)")
        #expect(number(rows[1]["wastegatePercent"]) > 10 && number(rows[1]["backPressureBar"]) > 1.5 && (800...1300).contains(number(rows[1]["exhaustCelsius"])), "\(rows[1])")
        #expect(number(rows[1]["knockCostNm"]) > 0 && rows[1]["ignitionDelayDeg"] == nil && petrol["engine"]?["charger"]?.string == "turbo", "\(rows[1])")
        let charging = petrol["charging"]?.string ?? ""
        let fallen = String(format: "chokes at 0.16 kg/s and the boost falls to %.2f bar at 6200 rpm", number(rows[2]["boostBar"]))
        #expect(charging.contains("holds 2.15 bar") && charging.contains(fallen) && charging.contains("cannot pay for it: 1.24 bar at 1000 rpm"), "\(charging)")
        // What knock costs is said where it costs most, also as a share of the torque the engine would make at best spark.
        let dearest = rows.max { number($0["knockCostNm"]) < number($1["knockCostNm"]) } ?? rows[0]
        let (cost, torque) = (number(dearest["knockCostNm"]), number(dearest["torqueNm"]))
        let said = String(format: "costs up to %.0f N·m, %.0f %% of the torque at best spark, at %.0f rpm", cost, 100 * cost / (torque + cost), number(dearest["rpm"]))
        #expect(petrol["knock"]?.string?.contains(said) == true, "\(petrol["knock"] ?? "none") against \(said)")
        // Friction in its three parts at the speed of peak power, with the oil it was worked out for.
        let friction = petrol["friction"], top = rows[2]
        let parts = number(friction?["fixedBar"]) + number(friction?["loadBar"]) + number(friction?["oilShearBar"])
        #expect(abs(parts - number(top["frictionBar"])) < 0.01 && number(friction?["atRpm"]) == 6200 && friction?["oil"]?.string == "5W-30 at 90 °C", "\(friction ?? "none")")

        let added = await call("load_preset", ["preset": "i4-2.0-tdi"])
        let root = try #require(added.result["root"]?.string)
        let diesel = await call("engine_bench", ["engine": .string(root), "speeds": [2000]]).result
        guard case .array(let lit)? = diesel["points"], lit.count == 1 else {
            Issue.record("no points: \(diesel)")
            return
        }
        #expect((1...5).contains(number(lit[0]["ignitionDelayDeg"])) && (1...10).contains(number(lit[0]["pressureRiseBarPerDeg"])) && lit[0]["sparkRetardDeg"] == nil, "\(lit[0])")
        #expect(diesel["engine"]?["ignition"]?.string == "compression" && diesel["knock"] == nil && diesel["ignition"]?.string?.contains("delay") == true, "\(diesel)")
    }

    @Test func aFuelIsDescribedFromItsMakeUp() async throws {
        let petrol = await call("fuel_properties", ["fuel": "95"]).result
        #expect(abs(number(petrol["heatMJkg"]) - 43.0) < 0.1 && petrol["ratings"]?["ron"] == 95 && abs(number(petrol["chargeCoolingK"]) - 21.2) < 0.2, "\(petrol)")
        let blend = await call("fuel_properties", ["parts": [["substance": "ethanol", "share": 0.85], ["substance": "isooctane", "share": 0.15]], "basis": "volume"]).result
        #expect(abs(number(blend["airFuelRatio"]) - 9.85) < 0.1 && blend["ratings"] == [:] && number(blend["densityKgM3"]) > 760, "\(blend)")
        let gas = await call("fuel_properties", ["parts": [["substance": "hydrogen", "share": 1]], "state": "gas"]).result
        #expect(abs(number(gas["displacedAirPercent"]) - 29.5) < 0.2 && gas["densityKgM3"] == nil && number(gas["chargeCoolingK"]) == 0, "\(gas)")
    }

    @Test func aMistakeIsAnsweredWithWhatWouldWork() async throws {
        let none = await call("engine_bench", [:]).result["error"]?.string
        #expect(none?.hasPrefix("there is no engine: add one with load_preset (i4-1.8") == true, "\(none ?? "none")")
        let preset = await call("fuel_properties", ["fuel": "kerosene 2"]).result["error"]?.string
        #expect(preset?.contains("the presets are 92, 95") == true, "\(preset ?? "none")")
        let substance = await call("fuel_properties", ["parts": [["substance": "unobtainium", "share": 1]]]).result["error"]?.string
        #expect(substance?.hasPrefix("parts[0].substance unobtainium is neither in the table (nitrogen, oxygen") == true, "\(substance ?? "none")")
        #expect(substance?.hasSuffix("nor a substance component of the project; give smiles for one of your own") == true)
        let liquidGas = await call("fuel_properties", ["parts": [["substance": "methane", "share": 1]]]).result["error"]?.string
        #expect(liquidGas == "a fuel of one's own: CH4 is known here only as a gas: give its state as gas", "\(liquidGas ?? "none")")
        _ = await call("load_preset", ["preset": "i4-1.8"])
        _ = await call("set_parameter", ["component": "engine1", "key": "cylinders", "value": "7"])
        let seven = await call("engine_bench", [:]).result["error"]?.string
        #expect(seven == "an inline engine has 1 to 6 or 8 cylinders", "\(seven ?? "none")")
    }
}

/// `engine_cooling`: the coolant, oil and walls of an engine of the project at a car's speed in the air of a place.
@MainActor @Suite struct EngineCoolingToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let tools: ToolBox

    init() throws {
        tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func onTheMotorwayTheThermostatHolds() async throws {
        // The 1.8 l four at 3000 rpm and 90 km/h on a mild day: its coolant inside the thermostat's band, its oil above it, no warning.
        _ = await call("load_preset", ["preset": "i4-1.8"])
        let result = await call("engine_cooling", ["vehicleSpeedKmh": 90, "speeds": [3000]])
        guard case .array(let points)? = result["points"], let point = points.first else {
            Issue.record("no points: \(result)")
            return
        }
        #expect((88...100).contains(number(point["coolantC"])) && number(point["oilC"]) > number(point["coolantC"]) && point["warnings"] == [], "\(point)")
        #expect(number(point["wallC"]) > number(point["coolantC"]) && number(result["air"]?["pressureKPa"]) == 101.3, "\(result)")
        // Four tenths of 25 m/s reach the radiator's face, the fan off.
        #expect(number(point["radiatorAirMs"]) == 10 && point["fanRunning"] == false, "\(point)")
    }

    @Test func aSmallRadiatorBoilsInAHotJam() async throws {
        // A tenth of the radiator, standing in 40 °C air at full throttle: the fan runs, the thermostat is wide open, the coolant boils.
        _ = await call("load_preset", ["preset": "i4-1.8"])
        _ = await call("set_parameter", ["component": "engine1", "key": "radiatorConductance", "value": "100 W/K"])
        let result = await call("engine_cooling", ["vehicleSpeedKmh": 0, "ambientC": 40, "speeds": [3000]])
        guard case .array(let points)? = result["points"], let point = points.first, case .array(let warnings)? = point["warnings"] else {
            Issue.record("no points: \(result)")
            return
        }
        #expect(point["fanRunning"] == true && warnings.count == 2 && number(point["coolantC"]) > number(point["boilsC"]), "\(point)")
        // Up 2500 m the engine breathes thinner air and makes less.
        let high = await call("engine_cooling", ["vehicleSpeedKmh": 0, "ambientC": 40, "altitudeM": 2500, "speeds": [3000]])
        guard case .array(let upper)? = high["points"], let up = upper.first else {
            Issue.record("no points: \(high)")
            return
        }
        #expect(number(up["torqueNm"]) < 0.8 * number(point["torqueNm"]) && number(high["air"]?["pressureKPa"]) < 75, "\(up)")
    }
}
