import CrucibleCore
import CrucibleVehicle
import CrucibleWorld
import Foundation

/// A car driven as a magazine tests one, on Project Chrono's vehicle dynamics through the bridge `scripts/build-vehicle` builds.
extension ToolBox {
    static var vehicleTools: [Tool] { [vehicleTestTool] }

    static let vehicleTestTool = Tool(
        spec: ToolSpec(
            name: "vehicle_test",
            description: """
                Drive a car the way a magazine tests one, on Project Chrono's vehicle dynamics (Chrono::Vehicle, TMeasy tyres, an \
                antilock system): test acceleration (full throttle from rest; speedsKmh: the speeds to time), braking (from fromKmh to \
                a stop) or skidpad (a circle of radiusM, 45.72 m when left out, driven faster and faster until the car runs wide; the \
                answer is the most lateral g it held). car: "bmw_335i" (a real BMW 335i Coupé E92 from its published numbers, each with its \
                source: the car to prefer), "bmw_e90" (Chrono's own approximate E90) or "sedan", or a car of its own as \
                an object {name, mass kg as tested, frontShare, centreHeight m, wheelbase m, frontTrack, rearTrack, torque: [[rpm, Nm], \
                …], maxRPM, gears (as published, 3.77 for a first gear of 3.77:1), finalDrive, shiftUp, shiftDown rpm, drive: front or \
                rear, tire: {width mm, aspect %, rim inches, loadIndex, friction on dry asphalt, rollingResistance}, frontBrake, \
                rearBrake (Nm on each wheel), dragCoefficient, frontalArea m2, sources: [where each number came from]}. surface: \
                \(WorldSurface.allCases.map(\.rawValue).joined(separator: ", ")) (asphalt when left out): the tyre's grip and \
                rolling scaled from asphalt as the surfaces' table has them. slopePercent: the road rising along the test, below 0 \
                falling. antilock: false brakes with locking wheels.
                """,
            parameters: schema(
                ["test": "acceleration, braking or skidpad", "surface": "what the road is made of; asphalt when left out"],
                required: ["car", "test"],
                extra: [
                    "car": [
                        "description": "bmw_335i, bmw_e90, sedan, or a car of its own as an object of its published numbers",
                        "anyOf": [["type": "string"], ["type": "object"]],
                    ],
                    "speedsKmh": ["type": "array", "items": ["type": "number"], "description": "acceleration: the speeds to time, km/h"],
                    "fromKmh": ["type": "number", "description": "braking: the speed it starts from, km/h"],
                    "radiusM": ["type": "number", "description": "skidpad: the circle's radius, m; 45.72 (300 ft) when left out"],
                    "slopePercent": ["type": "number", "description": "the road's rise along the test, %; below 0 downhill"],
                    "antilock": ["type": "boolean", "description": "false to brake with locking wheels"],
                ]))
    ) { box, arguments, _ in
        try await box.vehicleTest(arguments)
    }

    func vehicleTest(_ arguments: JSONValue) async throws -> JSONValue {
        guard ChronoVehicle.isAvailable() else { throw Failure("the vehicle bridge is not built here (scripts/build-vehicle)") }
        guard let test = arguments["test"]?.string.flatMap(ChronoVehicle.Test.init(rawValue:)) else {
            throw Failure("test is acceleration, braking or skidpad")
        }
        let surfaceName = arguments["surface"]?.string ?? WorldSurface.asphalt.rawValue
        guard let surface = WorldSurface(rawValue: surfaceName) else {
            throw Failure("surface \(surfaceName) is none of \(WorldSurface.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        let speeds: [Double]
        if case .array(let given)? = arguments["speedsKmh"] { speeds = given.compactMap(\.number).map { $0 / 3.6 } } else { speeds = [] }
        let from = arguments["fromKmh"]?.number.map { $0 / 3.6 }
        if test == .braking && from == nil { throw Failure("braking needs fromKmh, the speed it starts from") }
        // A straight 2 km road rising by the slope.
        let profile = arguments["slopePercent"]?.number.map { [[0.0, 0], [2000, 20 * $0]] }
        let antilock = arguments["antilock"] != .bool(false), radius = arguments["radiusM"]?.number
        let vehicle = ChronoVehicle(), answer: ChronoVehicle.Answer, trust: String
        do {
            switch arguments["car"] {
            case .string("bmw_335i")?:
                answer = try await vehicle.run(.bmw335iE92, test, speeds: speeds, from: from, on: surface, profile: profile, antilock: antilock, radius: radius, timeout: 600)
                trust = "A BMW 335i Coupé (E92) from its published numbers (the sources are in the car's spec), the tyre's grip the 0.87 g Car and Driver measured on the skidpad. "
                    + "Chrono drives it to 60 mph in 6.0 s (BMW says 5.5, MotorWeek measured 5.3), stops it from 70 mph in 52 m (Car and Driver 48.8) and holds 0.83 g on the skidpad (0.87)."
            case .string(let model)?:
                guard ["bmw_e90", "sedan"].contains(model) else { throw Failure("car \(model) is none of bmw_335i, bmw_e90, sedan, or a car of its own") }
                // Chrono's own cars keep their own tyres; the ground's grip carries the surface.
                let grip = 0.9 * surface.friction / WorldSurface.asphalt.friction
                let request = ChronoVehicle.Request(
                    model: model, test: test, speeds: speeds, from: from, antilock: antilock, profile: profile, radius: radius, friction: grip)
                answer = try await vehicle.run(request, timeout: 600)
                trust = model == "bmw_e90"
                    ? "Chrono's E90 is approximate: 1910 kg against the real 330i's 1500-1560, its engine a 335i scaled to 200 kW. The antilock system is ours, its thresholds estimated."
                    : "Chrono's generic sedan, no real car. The antilock system is ours, its thresholds estimated."
            case .object?:
                let spec = try Self.vehicleSpec(arguments["car"])
                answer = try await vehicle.run(spec, test, speeds: speeds, from: from, on: surface, profile: profile, antilock: antilock, radius: radius, timeout: 600)
                trust = "As true as the car's numbers and the TMeasy tyre fitted to its load index; the suspension is Chrono's sedan's, set to ride at 1.3 and 1.5 Hz."
            default:
                throw Failure("car is bmw_335i, bmw_e90, sedan, or a car of its own as an object")
            }
        } catch let failure as ChronoVehicle.Failure {
            throw Failure(failure.description)
        }
        return Self.vehicleAnswer(answer, test: test, trust: trust)
    }

    /// A car of its own from its object, every number named.
    static func vehicleSpec(_ value: JSONValue?) throws -> VehicleSpec {
        do {
            let data = try JSONSerialization.data(withJSONObject: foundation(value ?? .null))
            return try JSONDecoder().decode(VehicleSpec.self, from: data)
        } catch DecodingError.keyNotFound(let key, let context) {
            let path = (context.codingPath.map(\.stringValue) + [key.stringValue]).joined(separator: ".")
            throw Failure("car: \(path) is missing")
        } catch DecodingError.typeMismatch(_, let context), DecodingError.dataCorrupted(let context), DecodingError.valueNotFound(_, let context) {
            throw Failure("car: \(context.codingPath.map { $0.stringValue }.joined(separator: ".")) \(context.debugDescription)")
        } catch {
            throw Failure("car: \(error)")
        }
    }

    static func vehicleAnswer(_ answer: ChronoVehicle.Answer, test: ChronoVehicle.Test, trust: String) -> JSONValue {
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        var fields: [String: JSONValue] = ["car": .string(answer.model), "massKg": rounded(answer.mass), "trust": .string(trust)]
        switch test {
        case .acceleration:
            fields["reached"] = .array(answer.reached.map { ["kmh": rounded($0.speed * 3.6), "seconds": rounded($0.time), "metres": rounded($0.distance)] })
            fields["topKmh"] = rounded(answer.top * 3.6)
        case .braking:
            if let stop = answer.stop {
                let from = answer.samples.map { $0[1] }.max() ?? 0
                fields["stop"] = ["metres": rounded(stop.distance), "seconds": rounded(stop.time), "g": rounded(from * from / (2 * stop.distance) / 9.80665)]
            }
        case .skidpad:
            if let pad = answer.skidpad {
                fields["skidpad"] = ["lateralG": rounded(pad.lateral / 9.80665), "speedKmh": rounded(pad.speed * 3.6), "radiusM": rounded(pad.radius)]
            }
        }
        return .object(fields)
    }
}
