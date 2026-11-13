import Foundation

/// The weather near the ground: the air's temperature, pressure and humidity at the surface, the wind at 10 m with the profile's exponent,
/// and the gusts on it. The presets are typical days to start from, not a climate's statistics (не проверено), save that the gusts are the
/// specification's light, moderate and severe.
public struct WorldWeather: Equatable, Sendable {
    public var name: String
    public var title: String
    /// K at the surface.
    public var temperature: Double
    /// Pa at the surface.
    public var pressure: Double
    /// 0 to 1.
    public var relativeHumidity: Double
    public var wind: WorldWind
    public var gusts: WorldGusts?

    public init(name: String, title: String, temperature: Double, pressure: Double, relativeHumidity: Double, wind: WorldWind, gusts: WorldGusts?) {
        self.name = name
        self.title = title
        self.temperature = temperature
        self.pressure = pressure
        self.relativeHumidity = relativeHumidity
        self.wind = wind
        self.gusts = gusts
    }

    /// The air at the surface: the moist air's density, the speed of sound as √(1.4 p / ρ), and the viscosity by Sutherland.
    public var air: WorldAir {
        let density = WorldHumidity.density(pressure: pressure, temperature: temperature, relativeHumidity: relativeHumidity)
        return WorldAir(
            pressure: pressure, temperature: temperature, density: density, speedOfSound: (1.4 * pressure / density).squareRoot(),
            viscosity: 1.458e-6 * pow(temperature, 1.5) / (temperature + 110.4))
    }

    private static func west(_ speed: Double) -> WorldWind { WorldWind(speed10: speed, from: 1.5 * .pi, exponent: 1.0 / 7) }

    public static let presets: [WorldWeather] = [
        WorldWeather(name: "calm", title: "Штиль, стандартная атмосфера", temperature: 288.15, pressure: 101_325, relativeHumidity: 0, wind: west(0), gusts: nil),
        WorldWeather(name: "breezy", title: "Свежий ветер", temperature: 288.15, pressure: 101_325, relativeHumidity: 0.6, wind: west(5), gusts: .light),
        WorldWeather(name: "windy", title: "Сильный ветер", temperature: 285.15, pressure: 100_500, relativeHumidity: 0.6, wind: west(12), gusts: .moderate),
        WorldWeather(name: "storm", title: "Шторм", temperature: 283.15, pressure: 98_000, relativeHumidity: 0.9, wind: west(20), gusts: .severe),
        WorldWeather(name: "heat", title: "Жара +35 °C", temperature: 308.15, pressure: 101_000, relativeHumidity: 0.3, wind: west(2), gusts: nil),
        WorldWeather(name: "frost", title: "Мороз −25 °C", temperature: 248.15, pressure: 103_000, relativeHumidity: 0.8, wind: west(2), gusts: nil),
        WorldWeather(name: "tropics", title: "Тропики, влажно", temperature: 303.15, pressure: 101_000, relativeHumidity: 0.85, wind: west(3), gusts: .light),
        WorldWeather(name: "highlands", title: "Высокогорье, около 3 км", temperature: 273.15, pressure: 70_000, relativeHumidity: 0.5, wind: west(8), gusts: .light),
    ]
}
