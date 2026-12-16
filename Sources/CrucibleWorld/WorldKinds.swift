import CrucibleCore
import Foundation

/// A place in the world as a component of the model: its geodetic latitude and longitude, its height above sea level, the moment in UT
/// the world's clock stands at there, and the weather over it.
public enum WorldKinds {
    public struct Problem: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    private static func degrees(_ key: String, _ value: Double, hard: ClosedRange<Double>, ru: [String], en: [String], doc: String) -> ParameterSpec {
        ParameterSpec(
            key: ParamKey(key), domain: .number(dimension: .dimensionless, display: "deg", hard: hard.lowerBound * .pi / 180...hard.upperBound * .pi / 180, typical: hard.lowerBound * .pi / 180...hard.upperBound * .pi / 180),
            defaultValue: .number(value * .pi / 180), names: [.ru: ru, .en: en], doc: [.ru: doc], group: "Место")
    }

    private static func whole(_ key: String, _ value: Int, _ range: ClosedRange<Int>, ru: [String], en: [String], doc: String) -> ParameterSpec {
        ParameterSpec(key: ParamKey(key), domain: .integer(range), defaultValue: .integer(value), names: [.ru: ru, .en: en], doc: [.ru: doc], group: "Время")
    }

    public static let site = ComponentSpec(
        kind: "site", names: [.ru: "Место в мире", .uk: "Місце у світі", .en: "Place in the world"],
        parameters: [
            degrees("latitude", 50.45, hard: -90...90, ru: ["широта"], en: ["latitude"], doc: "Геодезическая широта WGS 84, к северу — плюс."),
            degrees("longitude", 30.52, hard: -180...180, ru: ["долгота"], en: ["longitude"], doc: "Долгота, к востоку от Гринвича — плюс."),
            ParameterSpec(
                key: "height", domain: .number(dimension: .length, display: "m", hard: -500...9000, typical: -100...5000), defaultValue: .number(179),
                names: [.ru: ["высота над морем", "высота"], .en: ["height above sea level", "elevation"]], doc: [.ru: "Высота места над уровнем моря."], group: "Место"),
            whole("year", 2026, 1900...2100, ru: ["год"], en: ["year"], doc: "Год по всемирному времени."),
            whole("month", 1, 1...12, ru: ["месяц"], en: ["month"], doc: "Месяц, от 1."),
            whole("day", 1, 1...31, ru: ["день", "число"], en: ["day"], doc: "День месяца."),
            whole("hour", 12, 0...23, ru: ["час"], en: ["hour"], doc: "Час по всемирному времени (UTC), не по местному."),
            whole("minute", 0, 0...59, ru: ["минута"], en: ["minute"], doc: "Минута."),
            ParameterSpec(
                key: "weather", domain: .choice(WorldWeather.presets.map { ChoiceOption(id: $0.name, names: [.ru: [$0.title], .en: [$0.name]]) }),
                defaultValue: .choice("calm"), names: [.ru: ["погода"], .en: ["weather"]],
                doc: [.ru: "Пресет погоды: насколько воздух теплее стандартной атмосферы, давление у моря, влажность, ветер и порывы."], group: "Погода"),
        ])

    public static func register(in registry: inout ComponentRegistry) throws(SchemaError) {
        try registry.register(site)
    }

    /// The first place of the project by id, or none.
    public static func firstSiteID(in graph: ModelGraph) -> ComponentID? {
        graph.components.values.filter { $0.kind == site.kind }.map(\.id).min { $0.raw < $1.raw }
    }

    /// The place `id` names.
    public static func site(of id: ComponentID, in graph: ModelGraph, registry: ComponentRegistry) throws(Problem) -> WorldSite {
        guard let component = graph.components[id] else { throw Problem("there is no component \(id.raw)") }
        guard component.kind == site.kind else { throw Problem("\(id.raw) is a \(component.kind), not a place in the world") }
        let read = ComponentValues(graph: graph, registry: registry, id: id)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = DateComponents(
            year: read.integer("year"), month: read.integer("month"), day: read.integer("day"), hour: read.integer("hour"), minute: read.integer("minute"))
        guard parts.isValidDate(in: calendar), let date = calendar.date(from: parts) else {
            throw Problem("\(read.integer("day")).\(read.integer("month")).\(read.integer("year")) is no day")
        }
        guard let weather = WorldWeather.presets.first(where: { $0.name == read.choice("weather") }) else { throw Problem("there is no weather \(read.choice("weather"))") }
        return WorldSite(latitude: read.number("latitude"), longitude: read.number("longitude"), height: read.number("height"), date: date, weather: weather)
    }
}
