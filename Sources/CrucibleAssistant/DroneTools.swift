import CrucibleCore
import CrucibleDrone
import CrucibleFlow
import CrucibleWorld
import Foundation
import simd

/// The tool that flies a drone of the project — a quadcopter's mission by its own instruments in the wind, a wing's heading, speed
/// and height — and tells how long it lasts on its battery.
extension ToolBox {
    static let droneFlyTool = Tool(
        spec: ToolSpec(
            name: "drone_fly",
            description: """
                Flies a drone of the project, a component of kind drone, and tells how long it lasts on its battery; times on a \
                battery are reckoned to 85 % of its capacity or 3.5 V a cell under load, as eCalc's sizing does. drone: id of a \
                drone component, the first drone when left out. A quadcopter (model camera_quad or fpv_quad) is told how long it \
                hovers on a full battery in still air, against its maker's sheet. With mission, legs parted by ";" — "goto x y z" \
                (metres from where it took off: x east, y north, z up), "hold s" (seconds where it is), "home h" (back over where it \
                took off at h metres), "land" — it takes off and flies them by its own satellites, compass, barometer and inertial \
                unit for seconds at most, and is told when each leg was done, where it landed and the charge it drew. A wing (model \
                trainer) starts in level flight northwards and flies heading (degrees clockwise from north, 0 when left out), \
                speedMs (its airspeed, 15 when left out) and heightM (50 when left out) for seconds; it is told where it is and how \
                it flies at the end, its trim and stall speed, and how long it cruises at that speed on a full battery. seconds: \
                120 when left out, 600 at most. windMs and windFromDeg (where it blows from, clockwise from north, 0 when left out) \
                set a steady wind; gusts true adds Dryden's gusts, as strong as that wind at 20 ft, to a quadcopter's flight.
                """,
            parameters: schema(
                ["drone": "id of a drone component; the first drone when left out", "mission": "a quadcopter's legs, as \"goto 10 0 5; hold 3; home 5; land\""],
                required: [],
                extra: [
                    "seconds": ["type": "number", "description": "how long to fly at most; 120 when left out, 600 at most"],
                    "heading": ["type": "number", "description": "a wing's heading, degrees clockwise from north; 0 when left out"],
                    "speedMs": ["type": "number", "description": "a wing's airspeed; 15 when left out"],
                    "heightM": ["type": "number", "description": "a wing's height; 50 when left out"],
                    "windMs": ["type": "number", "description": "a steady wind's speed; none when left out"],
                    "windFromDeg": ["type": "number", "description": "where the wind blows from, degrees clockwise from north; 0 when left out"],
                    "gusts": ["type": "boolean", "description": "Dryden's gusts on a quadcopter's flight, as strong as the wind at 20 ft"],
                ]))
    ) { box, arguments, _ in
        try await box.droneFly(arguments)
    }

    func droneFly(_ arguments: JSONValue) async throws -> JSONValue {
        let drone: Component
        if arguments["drone"]?.string != nil {
            drone = try component(arguments, "drone")
            guard drone.kind == DroneKinds.drone.kind else { throw Failure("\(drone.id.raw) is no drone") }
        } else if let first = store.graph.components.values.filter({ $0.kind == DroneKinds.drone.kind }).min(by: { $0.id.raw < $1.id.raw }) {
            drone = first
        } else {
            throw Failure("there is no drone: add one with add_component kind drone (model camera_quad, fpv_quad or trainer)")
        }
        guard case .choice(let model)? = store.graph.value(of: drone.id, key: "model", registry: store.registry) else { throw Failure("\(drone.id.raw) has no model") }
        let seconds = arguments["seconds"]?.number ?? 120, windSpeed = arguments["windMs"]?.number ?? 0, from = arguments["windFromDeg"]?.number ?? 0
        guard seconds > 0, seconds <= 600 else { throw Failure("seconds is how long to fly, above 0 and 600 at most") }
        guard windSpeed >= 0, windSpeed <= 30 else { throw Failure("windMs is the wind's speed, from 0 to 30") }
        var answer: [String: JSONValue] = ["drone": .string(drone.id.raw), "model": .string(model)]
        if model == "trainer" {
            guard arguments["mission"] == nil, arguments["gusts"] == nil else { throw Failure("a wing flies heading, speedMs and heightM: mission and gusts are a quadcopter's") }
            try await flyWing(arguments, seconds: seconds, wind: Self.wind(windSpeed, from: from, northFirst: true), into: &answer)
        } else {
            guard arguments["heading"] == nil, arguments["speedMs"] == nil, arguments["heightM"] == nil else {
                throw Failure("a quadcopter flies a mission: heading, speedMs and heightM are a wing's")
            }
            guard arguments["gusts"] == nil || arguments["gusts"] == .bool(true) || arguments["gusts"] == .bool(false) else { throw Failure("gusts must be true or false") }
            let gusts = arguments["gusts"] == .bool(true)
            if gusts, windSpeed == 0 { throw Failure("gusts are as strong as the wind: give windMs") }
            let wind = Self.wind(windSpeed, from: from, northFirst: false)
            try await flyQuad(model, arguments, seconds: seconds, wind: wind, gusts: gusts ? WorldGusts(windAt20Feet: windSpeed) : nil, into: &answer)
        }
        return .object(answer)
    }

    /// A wind of `speed` m/s blowing from `degrees` clockwise from north, towards the opposite way, in a world whose x is north and
    /// y east — a wing's — or whose x is east and y north — a quadcopter's.
    static func wind(_ speed: Double, from degrees: Double, northFirst: Bool) -> SIMD3<Double> {
        let from = degrees * .pi / 180, north = -speed * cos(from), east = -speed * sin(from)
        return northFirst ? SIMD3(north, east, 0) : SIMD3(east, north, 0)
    }

    /// A quadcopter's legs from words: "goto x y z", "hold s", "home h" and "land", parted by ";".
    static func legs(_ text: String) throws -> [Mission.Leg] {
        let parts = text.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { throw Failure("a mission is legs parted by \";\": goto x y z, hold s, home h, land") }
        return try parts.map { part in
            let words = part.split(whereSeparator: \.isWhitespace).map(String.init), numbers = words.dropFirst().compactMap { Double($0) }
            switch (words[0].lowercased(), numbers.count, words.count) {
            case ("goto", 3, 4):
                guard numbers[2] >= 0 else { throw Failure("\"\(part)\": z is the height above the ground, 0 or more") }
                return .goTo(SIMD3(numbers[0], numbers[1], numbers[2]))
            case ("hold", 1, 2) where numbers[0] > 0: return .hold(numbers[0])
            case ("home", 1, 2) where numbers[0] > 0: return .returnHome(height: numbers[0])
            case ("land", 0, 1): return .land
            default: throw Failure("a leg is \"goto x y z\", \"hold s\", \"home h\" (h above 0) or \"land\", not \"\(part)\"")
            }
        }
    }

    private func flyQuad(_ model: String, _ arguments: JSONValue, seconds: Double, wind: SIMD3<Double>, gusts: WorldGusts?, into answer: inout [String: JSONValue]) async throws {
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        let quad = try model == "fpv_quad" ? DronePresets.fpvQuad() : DronePresets.cameraQuad()
        let sheet = model == "fpv_quad" ? (name: "DJI FPV: about 16 minutes' hover in still air", minutes: 16.0) : (name: "3DR IRIS+: up to 22 minutes without a gimbal", minutes: 22.0)
        let legs = try arguments["mission"]?.string.map(Self.legs)
        report("Лечу «\(model)»")
        let (hover, log) = try await Task.detached { () throws -> (Double, Flight.Log?) in
            guard let legs else { return (quad.hoverTime(), nil) }
            var flight = Flight(quad)
            (flight.wind, flight.gusts) = (wind, gusts)
            return (quad.hoverTime(), try flight.fly(Mission(legs: legs), for: seconds))
        }.value
        answer["massKg"] = rounded(quad.mass)
        answer["hoverMinutes"] = rounded(hover / 60)
        answer["sheet"] = .string(sheet.name)
        answer["sheetMinutes"] = rounded(sheet.minutes)
        var trust =
            model == "fpv_quad"
            ? "Hovers about 31 % longer than DJI's sheet says: no electronics draw from its battery, and its motor and propeller are stand-ins for DJI's own, which are not published."
            : "Hovers within 8 % of the IRIS+'s sheet; its motor and propeller are stand-ins for 3DR's own, which are not published."
        if let log {
            answer["legsDone"] = .array(log.legsDone.map(rounded))
            answer["legs"] = .number(Double(legs?.count ?? 0))
            answer["seconds"] = rounded(log.times.last ?? 0)
            answer["drawnAh"] = rounded(log.drawn)
            answer["drawnShare"] = rounded(log.drawn / quad.battery.capacity)
            let end = log.positions.last ?? SIMD3()
            answer["at"] = ["x": rounded(end.x), "y": rounded(end.y), "z": rounded(end.z)]
            answer["landed"] = log.landed.map { ["x": rounded($0.x), "y": rounded($0.y), "fromStartM": rounded(simd_length(SIMD2($0.x, $0.y)))] } ?? .null
            trust += " Flown by its own instruments — satellites spread by a metre and more — over flat ground; a rotor's thrust does not grow with its speed through the air."
        }
        answer["trust"] = .string(trust)
    }

    private func flyWing(_ arguments: JSONValue, seconds: Double, wind: SIMD3<Double>, into answer: inout [String: JSONValue]) async throws {
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        var wing = try DronePresets.trainer()
        let speed = arguments["speedMs"]?.number ?? 15, height = arguments["heightM"]?.number ?? 50, heading = (arguments["heading"]?.number ?? 0) * .pi / 180
        let a = wing.airframe, stall = (2 * a.mass * Multicopter.gravity / (wing.density * a.area * a.maximumLift)).squareRoot()
        guard speed >= 1.1 * stall, speed <= 30 else {
            throw Failure("speedMs is the wing's airspeed, from 1.1 times its stall speed, \(Digits.significant(1.1 * stall)) m/s, to 30, where its propeller's map ends")
        }
        guard height >= 20, height <= 3000 else { throw Failure("heightM is the wing's height, from 20 m to 3000 (it has no ground to meet)") }
        report("Лечу «trainer» курсом \(Int((heading * 180 / .pi).rounded()))°")
        let trim = wing.trim(speed: speed)
        wing.state = trim.state
        wing.state.position.z = -height
        let (start, cruise) = (wing, wing.cruiseTime(speed: speed))
        let flown = await Task.detached { () -> FixedWing in
            var (wing, pilot, controls) = (start, WingPilot(start, speed: speed, height: height), FixedWing.Controls())
            pilot.heading = heading
            for step in 0..<Int((seconds * 1000).rounded()) {
                if step % 10 == 0 { controls = pilot.controls(for: wing, wind: wind, seconds: 0.01) }
                wing.step(0.001, controls: controls, wind: wind)
            }
            return wing
        }.value
        let s = flown.state, angles = s.angles, air = flown.air(s, FixedWing.Controls(), wind: wind)
        answer["massKg"] = rounded(a.mass)
        answer["stallMs"] = rounded(stall)
        answer["trim"] = ["attackDeg": rounded(trim.attack * 180 / .pi), "throttle": rounded(trim.controls.throttle)]
        answer["cruiseMinutes"] = rounded(cruise / 60)
        answer["seconds"] = rounded(s.time)
        answer["at"] = ["northM": rounded(s.position.x), "eastM": rounded(s.position.y), "heightM": rounded(s.height)]
        answer["headingDeg"] = rounded((angles.heading * 180 / .pi + 360).truncatingRemainder(dividingBy: 360))
        answer["airspeedMs"] = rounded(air.speed)
        answer["groundSpeedMs"] = rounded(simd_length(SIMD2(s.velocity.x, s.velocity.y)))
        answer["drawnAh"] = rounded(flown.battery.drawn - start.battery.drawn)
        answer["trust"] = .string(
            "No maker's sheet behind this wing: its derivatives are typical of a light aircraft and not checked. Flown by its true state, "
                + "with Beard and McLain's climb, hold and descend zones for the height; checked against flight mechanics' formulas for "
                + "lift, trim, climb, glide and a turn's rate.")
    }
}
