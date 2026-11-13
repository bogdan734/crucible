import CrucibleCore
import CrucibleWorld
import Foundation

extension ToolBox {
    static var worldTools: [Tool] { [worldConditionsTool] }

    static let worldConditionsTool = Tool(
        spec: ToolSpec(
            name: "world_conditions",
            description: """
                What the world is like at a place in the project (a component of kind site: latitude, longitude, height, year, month, \
                day, hour and minute in UT, weather: \(WorldWeather.presets.map(\.name).joined(separator: ", "))): the air there \
                (temperature, pressure, density, humidity, speed of sound) under the weather, which is the standard atmosphere warmer \
                by an offset at every height with its own sea-level pressure; the wind at 10 m and its gusts (Dryden, MIL-F-8785C); \
                the Sun's height, bearing and declination and the equation of time (NOAA's solar calculator); the Earth's magnetic field \
                (World Magnetic Model 2025, for 2025 to 2030): declination, inclination, total; and gravity. site: id, the first place \
                if left out. A place sets the air engine_cooling's engine breathes and the pad rocket_flight launches from, unless the \
                call gives its own.
                """,
            parameters: schema(["site": "id of a site component; the first site when left out"], required: []))
    ) { box, arguments, _ in
        try box.worldConditions(arguments)
    }

    /// The place `site` names, or the first of the project, or none.
    func site(_ arguments: JSONValue) throws -> (Component, WorldSite)? {
        let component: Component
        if arguments["site"]?.string != nil {
            component = try self.component(arguments, "site")
        } else if let first = store.graph.components.values.filter({ $0.kind == WorldKinds.site.kind }).min(by: { $0.id.raw < $1.id.raw }) {
            component = first
        } else {
            return nil
        }
        do { return (component, try WorldKinds.site(of: component.id, in: store.graph, registry: store.registry)) } catch { throw Failure("\(error)") }
    }

    func worldConditions(_ arguments: JSONValue) throws -> JSONValue {
        guard let (component, place) = try site(arguments) else { throw Failure("there is no place in the world: add one with add_component kind site") }
        let found: WorldSite.Conditions
        do { found = try place.conditions() } catch { throw Failure("\(error)") }
        func rounded(_ value: Double) -> JSONValue { .number(Digits.significant(value)) }
        let degree = Double.pi / 180
        var answer: [String: JSONValue] = [
            "site": .string(component.id.raw),
            "place": ["latitudeDeg": rounded(place.latitude / degree), "longitudeDeg": rounded(place.longitude / degree), "heightM": rounded(place.height)],
            "timeUTC": .string(ISO8601DateFormatter().string(from: place.date)), "weather": .string(place.weather.name),
            "air": [
                "celsius": rounded(found.air.temperature - 273.15), "pressureHPa": rounded(found.air.pressure / 100), "densityKgM3": rounded(found.air.density),
                "relativeHumidity": rounded(place.weather.relativeHumidity), "speedOfSoundMs": rounded(found.air.speedOfSound),
            ],
            "wind": ["speed10Ms": rounded(found.wind.speed10), "fromDeg": rounded(found.wind.from / degree)],
            "sun": [
                "elevationDeg": rounded(found.sun.elevation / degree), "azimuthDeg": rounded(found.sun.azimuth / degree),
                "declinationDeg": rounded(found.sun.declination / degree), "equationOfTimeMin": rounded(found.sun.equationOfTime / 60),
            ],
            "gravityMs2": rounded(found.gravity),
        ]
        if let sigma = found.gustSigma { answer["gustSigmaMs"] = ["along": rounded(sigma.x), "across": rounded(sigma.y), "up": rounded(sigma.z)] }
        if let field = found.magneticField {
            answer["magnetic"] = [
                "declinationDeg": rounded(field.declination / degree), "inclinationDeg": rounded(field.inclination / degree), "totalNT": rounded(field.total),
            ]
        } else if let note = found.magneticNote {
            answer["magnetic"] = ["note": .string(note)]
        }
        return .object(answer)
    }
}
