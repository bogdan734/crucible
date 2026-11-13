import Foundation

/// A place and a moment in the world: geodetic latitude and longitude, rad, height above sea level, m, the moment, and the weather.
public struct WorldSite: Equatable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var height: Double
    public var date: Date
    public var weather: WorldWeather

    public init(latitude: Double, longitude: Double, height: Double, date: Date, weather: WorldWeather) {
        self.latitude = latitude
        self.longitude = longitude
        self.height = height
        self.date = date
        self.weather = weather
    }

    /// What the world is like at a place: the air, the wind at 10 m and the gusts' σ along, across and up there, the Sun, the Earth's
    /// magnetic field (none, with the reason, where the model does not reach) and the normal gravity, m/s².
    public struct Conditions: Equatable, Sendable {
        public var air: WorldAir
        public var wind: WorldWind
        public var gustSigma: SIMD3<Double>?
        public var sun: WorldSun.Position
        public var magneticField: WorldMagnetism.Field?
        public var magneticNote: String?
        public var gravity: Double
    }

    /// The moment as a decimal year: the year and the share of it gone.
    public var decimalYear: Double {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let year = calendar.component(.year, from: date)
        let start = calendar.date(from: DateComponents(year: year))!, next = calendar.date(from: DateComponents(year: year + 1))!
        return Double(year) + date.timeIntervalSince(start) / next.timeIntervalSince(start)
    }

    public func conditions() throws(WorldGusts.Problem) -> Conditions {
        var (field, note): (WorldMagnetism.Field?, String?) = (nil, nil)
        do {
            field = try WorldMagnetism.wmm2025.field(latitude: latitude, longitude: longitude, height: height, year: decimalYear)
        } catch {
            note = "the World Magnetic Model 2025 holds from 2025.0 to 2030.0 and from 1 km under the ellipsoid to 850 km above: \(error)"
        }
        return Conditions(
            air: weather.air(at: height), wind: weather.wind, gustSigma: try weather.gusts?.scales(height: 10).sigma,
            sun: WorldSun.position(at: date, latitude: latitude, longitude: longitude), magneticField: field, magneticNote: note,
            gravity: WorldEllipsoid.normalGravity(latitude: latitude, height: height))
    }
}
