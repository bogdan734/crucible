import CrucibleChem
import CrucibleCore
import CrucibleEngine
import CrucibleRocket
import Foundation
import CrucibleWorld

/// The tool that settles an engine's coolant, oil and walls at a car's speed in the air of a place.
extension ToolBox {
    static let engineCoolingTool = Tool(
        spec: ToolSpec(
            name: "engine_cooling",
            description: """
                Settle an engine's temperatures at full throttle: the bench, the cooling circuit (pump, thermostat, radiator with the \
                car's speed and the fan, the engine parameters pumpFlow, thermostatOpens, thermostatFull, radiatorArea, \
                radiatorConductance, ramShare, fanSpeed, fanOn), the wall between gas and coolant and the oil (oilShare, \
                oilCoolerConductance, sumpConductance, oilFlow) worked until they agree. engine: id, the first engine if left out. \
                vehicleSpeedKmh: 0 in a traffic jam. ambientC: the air's temperature, 20 if left out. altitudeM: the place's \
                height, its pressure by the standard atmosphere; the engine breathes that air. speeds: rpm, three across its range \
                if left out. The answer, per speed: torque, power, coolant, oil and wall temperatures, the thermostat's opening, \
                whether the fan runs, the air's speed through the radiator, what the radiator sheds, the coolant's boiling point, warnings.
                """,
            parameters: schema(
                ["engine": "id of an engine component; the first engine when left out"], required: ["vehicleSpeedKmh"],
                extra: [
                    "vehicleSpeedKmh": ["type": "number", "description": "the car's speed, km/h; 0 standing"],
                    "ambientC": ["type": "number", "description": "air temperature, °C"],
                    "altitudeM": ["type": "number", "description": "height above sea level, m"],
                    "speeds": ["type": "array", "description": "rpm to settle at", "items": ["type": "number"]],
                ]))
    ) { box, arguments, _ in
        try await box.engineCooling(arguments)
    }

    private func engineCooling(_ arguments: JSONValue) async throws -> JSONValue {
        let engine: Component
        if arguments["engine"]?.string != nil {
            engine = try component(arguments, "engine")
        } else if let first = store.graph.components.values.filter({ $0.kind == EngineKinds.engine.kind }).min(by: { $0.id.raw < $1.id.raw }) {
            engine = first
        } else {
            throw Failure("there is no engine: add one with load_preset (\(EnginePresets.all.map(\.id).joined(separator: ", "))) or add_component kind engine")
        }
        let setup: EngineKinds.Bench
        do { setup = try EngineKinds.bench(of: engine.id, in: store.graph, registry: store.registry) } catch { throw Failure("\(error)") }
        guard let speedKmh = arguments["vehicleSpeedKmh"]?.number, speedKmh >= 0 else { throw Failure("vehicleSpeedKmh must be a number of 0 or more") }
        let air = (arguments["ambientC"]?.number ?? 20) + 273.15, altitude = arguments["altitudeM"]?.number ?? 0
        guard air > 200, air < 340 else { throw Failure("ambientC must lie between −73 and 67 °C") }
        let pressure = WorldAtmosphere.standard.at(altitude).pressure
        var speeds = [0.2, 0.5, 0.8].map { setup.speeds[0] + $0 * (setup.speeds[setup.speeds.count - 1] - setup.speeds[0]) }
        if case .array(let given)? = arguments["speeds"] {
            speeds = try given.map { value in
                guard let rpm = value.number, rpm > 0 else { throw Failure("speeds must be positive numbers of rpm") }
                return rpm
            }
        }
        // The engine breathes the place's air: its pressures scaled to it, its intake at its temperature.
        var spec = setup.spec
        let thinning = pressure / 101_325
        (spec.intakePressure, spec.exhaustPressure, spec.intakeTemperature) = (spec.intakePressure * thinning, spec.exhaustPressure * thinning, air)
        report("Считаю охлаждение «\(engine.name)»: \(speeds.count) точек")
        let (fuel, cooling, oilCooling, vehicle) = (setup.fuel, setup.cooling, setup.oilCooling, speedKmh / 3.6)
        let (gallery, wall) = ((Self.gallerySpeed, Self.galleryDiameter), (Self.wallThickness, Self.wallConductivity))
        let settled: [EngineThermal.Settled]
        do {
            settled = try await Task.detached {
                try speeds.map { rpm in
                    try EngineThermal.settle(
                        spec, fuel: fuel, rpm: rpm, cooling: cooling, oilCooling: oilCooling, vehicleSpeed: vehicle, ambient: (air, pressure),
                        gallery: gallery, wall: wall)
                }
            }.value
        } catch EngineCoolingCircuit.Problem.noAir {
            throw Failure("standing with no fan (fanSpeed 0) nothing carries the radiator's heat away: give the car a speed or the engine a fan")
        } catch {
            throw Failure("the temperatures did not settle: \(error)")
        }
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        let rows: [JSONValue] = zip(speeds, settled).map { rpm, found in
            var warnings: [String] = []
            if found.coolant.overheated {
                warnings.append(String(format: "the coolant at %.0f °C is past its boiling point at one atmosphere, %.0f °C: only the cap's pressure keeps it liquid", found.coolant.coolantTemperature - 273.15, found.coolant.boilingPoint - 273.15))
            }
            if found.coolant.thermostatOpening >= 1 { warnings.append("the thermostat is wide open: the radiator is at its limit") }
            return [
                "rpm": rounded(rpm), "torqueNm": rounded(found.point.torque), "powerKW": rounded(found.point.power / 1000),
                "coolantC": rounded(found.coolant.coolantTemperature - 273.15), "oilC": rounded(found.oilTemperature - 273.15),
                "wallC": rounded(found.wallTemperature - 273.15), "thermostatPercent": rounded(found.coolant.thermostatOpening * 100),
                "fanRunning": .bool(found.coolant.fanRunning), "radiatorKW": rounded(found.coolant.rejected / 1000),
                "radiatorAirMs": rounded(found.coolant.airSpeed),
                "boilsC": rounded(found.coolant.boilingPoint - 273.15), "warnings": .array(warnings.map { .string($0) }),
            ]
        }
        return [
            "engine": .string(engine.id.raw), "air": ["celsius": rounded(air - 273.15), "pressureKPa": rounded(pressure / 1000), "altitudeM": rounded(altitude)],
            "vehicleSpeedKmh": rounded(speedKmh), "points": .array(rows),
            "note": .string(
                "full throttle at each speed; the radiator a crossflow exchanger, its conductance growing as the air's flow to the 0.6 "
                    + "(не проверено); the wall a 10 mm gallery at 1.5 m/s behind 8 mm of aluminium; boiling at one atmosphere, a pressure cap raises it"),
        ]
    }
}
