import Foundation

/// The weather over a place: how much warmer than the standard atmosphere the air is at every height, its pressure at sea level, its
/// humidity, the wind at 10 m with the profile's exponent, and the gusts on it. The presets are typical days to start from, not a
/// climate's statistics (не проверено), save that the gusts are the specification's light, moderate and severe.
public struct WorldWeather: Equatable, Sendable {
    public var name: String
    public var title: String
    /// K over the standard atmosphere at every height.
    public var temperatureOffset: Double
    /// Pa at sea level.
    public var seaLevelPressure: Double
    /// 0 to 1.
    public var relativeHumidity: Double
    public var wind: WorldWind
    public var gusts: WorldGusts?

    public init(
        name: String, title: String, temperatureOffset: Double, seaLevelPressure: Double, relativeHumidity: Double, wind: WorldWind, gusts: WorldGusts?
    ) {
        self.name = name
        self.title = title
        self.temperatureOffset = temperatureOffset
        self.seaLevelPressure = seaLevelPressure
        self.relativeHumidity = relativeHumidity
        self.wind = wind
        self.gusts = gusts
    }

    /// The air at `height` m above sea level: the offset atmosphere's temperature and pressure there, the moist air's density, the
    /// speed of sound as √(1.4 p / ρ), and the viscosity by Sutherland.
    public func air(at height: Double) -> WorldAir {
        let dry = WorldAtmosphere.offset(temperature: temperatureOffset, seaLevelPressure: seaLevelPressure).at(height)
        let density = WorldHumidity.density(pressure: dry.pressure, temperature: dry.temperature, relativeHumidity: relativeHumidity)
        return WorldAir(pressure: dry.pressure, temperature: dry.temperature, density: density, speedOfSound: (1.4 * dry.pressure / density).squareRoot(), viscosity: dry.viscosity)
    }

    private static func west(_ speed: Double) -> WorldWind { WorldWind(speed10: speed, from: 1.5 * .pi, exponent: 1.0 / 7) }

    public static let presets: [WorldWeather] = [
        WorldWeather(name: "calm", title: "Штиль, стандартная атмосфера", temperatureOffset: 0, seaLevelPressure: 101_325, relativeHumidity: 0, wind: west(0), gusts: nil),
        WorldWeather(name: "breezy", title: "Свежий ветер", temperatureOffset: 0, seaLevelPressure: 101_325, relativeHumidity: 0.6, wind: west(5), gusts: .light),
        WorldWeather(name: "windy", title: "Сильный ветер", temperatureOffset: -3, seaLevelPressure: 100_500, relativeHumidity: 0.6, wind: west(12), gusts: .moderate),
        WorldWeather(name: "storm", title: "Шторм", temperatureOffset: -5, seaLevelPressure: 98_000, relativeHumidity: 0.9, wind: west(20), gusts: .severe),
        WorldWeather(name: "heat", title: "Жара, +35 °C у моря", temperatureOffset: 20, seaLevelPressure: 101_000, relativeHumidity: 0.3, wind: west(2), gusts: nil),
        WorldWeather(name: "frost", title: "Мороз, −25 °C у моря", temperatureOffset: -40, seaLevelPressure: 103_000, relativeHumidity: 0.8, wind: west(2), gusts: nil),
        WorldWeather(name: "tropics", title: "Тропики, влажно", temperatureOffset: 15, seaLevelPressure: 101_000, relativeHumidity: 0.85, wind: west(3), gusts: .light),
    ]
}
