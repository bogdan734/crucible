import Foundation
import Testing

@testable import CrucibleWorld

/// The Sun's place by NOAA's solar calculator against the almanac: the equinoxes and solstices of 2026 as the US Naval Observatory times
/// them, the equation of time's turning points, and the geometry of noon and of sunrise.
@Suite struct WorldSunTests {
    private let degree = Double.pi / 180

    /// A moment in UT.
    private func moment(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    @Test func theSunCrossesTheEquatorAtTheEquinoxesAndTurnsAtTheSolstices() {
        // USNO's 2026 (UT, to the minute): equinoxes 20 March 14:46 and 23 September 00:06, solstices 21 June 08:25 and 21 December
        // 20:50. At an equinox the declination crosses nought, within 0.005° of it at the minute given; at a solstice it turns, its
        // farthest within half an hour of the minute given and some 23.44° from the equator.
        for (equinox, rising) in [(moment(2026, 3, 20, 14, 46), true), (moment(2026, 9, 23, 0, 6), false)] {
            let (before, at, after) = (
                WorldSun.position(at: equinox.addingTimeInterval(-600), latitude: 0, longitude: 0).declination,
                WorldSun.position(at: equinox, latitude: 0, longitude: 0).declination,
                WorldSun.position(at: equinox.addingTimeInterval(600), latitude: 0, longitude: 0).declination
            )
            #expect(abs(at) < 0.005 * degree && (rising ? before < 0 && after > 0 : before > 0 && after < 0), "\(equinox): \(at / degree)°")
        }
        for (solstice, sign) in [(moment(2026, 6, 21, 8, 25), 1.0), (moment(2026, 12, 21, 20, 50), -1.0)] {
            let minutes = Array(-3000...3000)
            let farthest = minutes.max { sign * WorldSun.position(at: solstice.addingTimeInterval(Double($0) * 60), latitude: 0, longitude: 0).declination < sign * WorldSun.position(at: solstice.addingTimeInterval(Double($1) * 60), latitude: 0, longitude: 0).declination }!
            let declination = WorldSun.position(at: solstice, latitude: 0, longitude: 0).declination
            #expect(abs(farthest) <= 30 && abs(abs(declination) / degree - 23.44) < 0.01, "\(solstice): turns \(farthest) min off, \(declination / degree)°")
        }
    }

    @Test func theEquationOfTimeTurnsWhereTheAlmanacSays() {
        // At epoch 2000 (Wikipedia's table): least −14 min 15 s on 11 February and most +16 min 25 s on 3 November, nought on 15 April,
        // 13 June, 1 September and 25 December. In 2026 at noon each day: the extremes within 15 s and a day, the noughts within a day.
        let days = (0..<365).map { moment(2026, 1, 1, 12).addingTimeInterval(Double($0) * 86_400) }
        let equation = days.map { WorldSun.position(at: $0, latitude: 0, longitude: 0).equationOfTime }
        let day = { (month: Int, date: Int) -> Int in Int(moment(2026, month, date, 12).timeIntervalSince(days[0]) / 86_400) }
        let least = equation.indices.min { equation[$0] < equation[$1] }!, most = equation.indices.max { equation[$0] < equation[$1] }!
        #expect(abs(equation[least] - (-14 * 60 - 15)) < 15 && abs(least - day(2, 11)) <= 1, "least \(equation[least]) s on day \(least)")
        #expect(abs(equation[most] - (16 * 60 + 25)) < 15 && abs(most - day(11, 3)) <= 1, "most \(equation[most]) s on day \(most)")
        let crossings = equation.indices.dropLast().filter { (equation[$0] < 0) != (equation[$0 + 1] < 0) }
        for (month, date) in [(4, 15), (6, 13), (9, 1), (12, 25)] {
            #expect(crossings.contains { abs($0 - day(month, date)) <= 1 }, "no nought by \(date).\(month): \(crossings)")
        }
    }

    @Test func atNoonTheSunIsDueSouthAndAtSunriseOfAnEquinoxDueEast() {
        // In Kyiv (50.45° N, 30.52° E) at the moment of the June solstice's noon, when the hour angle is nought: due south at 90° − (φ − δ).
        let (latitude, longitude) = (50.45 * degree, 30.52 * degree)
        let morning = moment(2026, 6, 21, 9)
        let noonish = WorldSun.position(at: morning, latitude: latitude, longitude: longitude)
        // Apparent noon: 12:00 local apparent time, 12 h less the longitude's hours less the equation of time, in UT.
        let noon = moment(2026, 6, 21).addingTimeInterval(12 * 3600 - longitude / degree * 240 - noonish.equationOfTime)
        let sun = WorldSun.position(at: noon, latitude: latitude, longitude: longitude)
        #expect(abs(sun.azimuth - .pi) < 1e-3 && abs(sun.elevation - (.pi / 2 - (latitude - sun.declination))) < 1e-4, "\(sun)")
        // At the March equinox's moment the Sun rises due east wherever it is rising: on the equator at 90° W less the hour angle of
        // 14:46 UT, it stands on the horizon at azimuth 90°.
        let equinox = moment(2026, 3, 20, 14, 46)
        let atEquinox = WorldSun.position(at: equinox, latitude: 0, longitude: 0)
        let rising = (-90 - (14 * 60 + 46 + atEquinox.equationOfTime / 60) / 4 + 180) * degree
        let east = WorldSun.position(at: equinox, latitude: 0, longitude: rising)
        #expect(abs(east.elevation) < 0.01 * degree && abs(east.azimuth - .pi / 2) < 0.01 * degree, "\(east)")
    }
}
