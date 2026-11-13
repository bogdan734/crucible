import Foundation

/// The Sun as seen from the Earth by NOAA's solar calculator (its spreadsheets, after Meeus's "Astronomical Algorithms"; to about 0.01°
/// from 1950 to 2050): the Sun's mean longitude and anomaly in Julian centuries from J2000, the equation of the centre, the apparent
/// longitude with nutation, the obliquity of date, then the declination and the equation of time, and from the hour angle the height
/// and the bearing. The height is geometric, without the air's refraction.
public enum WorldSun {
    public struct Position: Equatable, Sendable {
        /// rad north of the celestial equator.
        public var declination: Double
        /// s: apparent solar time less mean solar time.
        public var equationOfTime: Double
        /// rad above the horizon.
        public var elevation: Double
        /// rad from north toward east.
        public var azimuth: Double
    }

    /// Where the Sun is at `date` (UT) from geodetic `latitude` and `longitude`, rad, east positive.
    public static func position(at date: Date, latitude: Double, longitude: Double) -> Position {
        let degree = Double.pi / 180
        let julian = date.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let t = (julian - 2_451_545) / 36_525
        let mean = (280.46646 + t * (36_000.76983 + t * 0.0003032)).truncatingRemainder(dividingBy: 360) * degree
        let anomaly = (357.52911 + t * (35_999.05029 - 0.0001537 * t)) * degree
        let eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        let centre = (sin(anomaly) * (1.914602 - t * (0.004817 + 0.000014 * t)) + sin(2 * anomaly) * (0.019993 - 0.000101 * t) + sin(3 * anomaly) * 0.000289) * degree
        let node = (125.04 - 1934.136 * t) * degree
        let apparent = mean + centre - (0.00569 + 0.00478 * sin(node)) * degree
        let meanObliquity = (23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60) * degree
        let obliquity = meanObliquity + 0.00256 * cos(node) * degree
        let declination = asin(sin(obliquity) * sin(apparent))
        let y = pow(tan(obliquity / 2), 2)
        let equation = y * sin(2 * mean) - 2 * eccentricity * sin(anomaly) + 4 * eccentricity * y * sin(anomaly) * cos(2 * mean)
            - 0.5 * y * y * sin(4 * mean) - 1.25 * eccentricity * eccentricity * sin(2 * anomaly)
        // The equation is an angle; in time the Earth turns a degree in 240 s.
        let equationOfTime = equation / degree * 240
        // The hour angle from the true solar time: UT, plus the equation of time, plus the longitude's time.
        let since = date.timeIntervalSince1970, day = since - floor(since / 86_400) * 86_400
        let solar = day + equationOfTime + longitude / degree * 240
        let hour = (solar / 240 - 180) * degree
        let sinElevation = sin(latitude) * sin(declination) + cos(latitude) * cos(declination) * cos(hour)
        let azimuth = atan2(-cos(declination) * sin(hour), sin(declination) * cos(latitude) - cos(declination) * sin(latitude) * cos(hour))
        // Rounding can carry the sine a hair past one straight overhead.
        return Position(
            declination: declination, equationOfTime: equationOfTime, elevation: asin(min(max(sinElevation, -1), 1)),
            azimuth: azimuth < 0 ? azimuth + 2 * .pi : azimuth)
    }
}
