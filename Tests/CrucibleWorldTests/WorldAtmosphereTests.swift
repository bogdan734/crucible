import Foundation
import Testing

@testable import CrucibleWorld

/// The air, the gravity and the wind a rocket flies through.
@Suite struct WorldAtmosphereTests {
    /// The geometric height, m, of a geopotential one on the standard's Earth of 6356.766 km.
    private func geometric(_ geopotential: Double) -> Double { 6_356_766 * geopotential / (6_356_766 - geopotential) }

    @Test(arguments: [
        (0.0, 101_325.0, 288.15), (11_000, 22_632.1, 216.65), (20_000, 5474.89, 216.65), (32_000, 868.019, 228.65), (47_000, 110.906, 270.65),
        (51_000, 66.9389, 270.65), (71_000, 3.95642, 214.65),
    ])
    func theStandardAtmosphereMatchesItsTable(_ height: Double, _ pressure: Double, _ temperature: Double) {
        // The bases of the 1976 standard's layers by geopotential height, as Wikipedia tabulates the standard (read 12.11.2026).
        let air = WorldAtmosphere.standard.at(geometric(height))
        #expect(abs(air.pressure / pressure - 1) < 1e-3 && abs(air.temperature - temperature) < 1e-6, "\(height): \(air)")
        // The density is the ideal gas's with the standard's molar mass and gas constant.
        #expect(abs(air.density - air.pressure * 0.0289644 / (8.31432 * air.temperature)) < 1e-12 * air.density)
    }

    @Test func theAirAtSeaLevelIsTheStandardsOwn() {
        // 1.2250 kg/m³, 340.29 m/s and 1.7894e-5 Pa·s (Sutherland with β 1.458e-6 and S 110.4 K, as the standard sets them).
        let air = WorldAtmosphere.standard.at(0)
        #expect(abs(air.density - 1.2250) < 1e-4 && abs(air.speedOfSound - 340.294) < 0.01 && abs(air.viscosity - 1.7894e-5) < 1e-9, "\(air)")
    }

    @Test func aboveEightySixKilometresThePressureFallsByItsScaleHeight() {
        // 0.3734 Pa at 86 km, where the layers end at 186.946 K; above, the air stays at that temperature and falls by e every
        // R T/(M g₀) of geopotential height.
        let top = WorldAtmosphere.standard.at(86_000)
        #expect(abs(top.pressure / 0.3734 - 1) < 1e-3 && abs(top.temperature - 186.946) < 1e-3, "\(top)")
        let scale = 8.31432 * 186.946 / (0.0289644 * 9.80665)
        let base = WorldAtmosphere.standard.at(geometric(84_852)), higher = WorldAtmosphere.standard.at(geometric(84_852 + scale))
        #expect(abs(higher.pressure / base.pressure - exp(-1)) < 1e-9 && higher.temperature == base.temperature, "\(higher)")
    }

    @Test func gravityFallsAsTheSquareOfTheDistance() {
        // μ/(R + h)² of a sphere of the mean radius: 9.8203 m/s² on the ground, a quarter of it one radius up.
        #expect(abs(WorldGravity.at(altitude: 0) - 9.82025) < 1e-4 && abs(WorldGravity.at(altitude: 6_371_008.8) * 4 - WorldGravity.at(altitude: 0)) < 1e-12)
    }

    @Test func windGrowsAsAPowerOfHeight() {
        // 5 m/s at 10 m from the west, the seventh-root law: 5 · 16^(1/7) at 160 m, blowing east; nothing on the ground.
        let wind = WorldWind(speed10: 5, from: 270 * .pi / 180, exponent: 1.0 / 7)
        let high = wind.velocity(at: 160)
        #expect(abs(high.x - 5 * pow(16, 1.0 / 7)) < 1e-12 && abs(high.y) < 1e-12 && high.z == 0, "\(high)")
        #expect(wind.velocity(at: 0) == .zero && wind.velocity(at: -3) == .zero)
    }

    @Test func humidAirIsLighterThanDry() {
        // Saturation over water at 20 and 30 °C, 2339 and 4247 Pa by IAPWS (as remembered: не проверено), within the fit's 0.4 %; air
        // saturated at 30 °C and one atmosphere is 1.6 % lighter than dry: water's 18 g/mol takes the place of air's 29.
        #expect(abs(WorldHumidity.saturation(temperature: 293.15) / 2339 - 1) < 4e-3 && abs(WorldHumidity.saturation(temperature: 303.15) / 4247 - 1) < 4e-3)
        let (wet, dry) = (WorldHumidity.density(pressure: 101_325, temperature: 303.15, relativeHumidity: 1), WorldHumidity.density(pressure: 101_325, temperature: 303.15, relativeHumidity: 0))
        let vapour = WorldHumidity.saturation(temperature: 303.15)
        #expect(abs(wet - ((101_325 - vapour) / (287.05 * 303.15) + vapour / (461.5 * 303.15))) < 1e-12 && abs(dry / wet - 1 - 0.016) < 0.002, "\(wet), \(dry)")
        #expect(abs(WorldHumidity.vapourFraction(pressure: 101_325, temperature: 303.15, relativeHumidity: 0.5) - 0.5 * vapour / 101_325) < 1e-15)
    }
}
