import Foundation
import Testing

@testable import CrucibleWorld

/// Weather to start from: how much warmer than the standard the air is, its pressure at sea level, its humidity, the wind near the ground
/// and its gusts; and the air at any height under it.
@Suite struct WorldWeatherTests {
    private func preset(_ name: String) throws -> WorldWeather { try #require(WorldWeather.presets.first { $0.name == name }, "no \(name)") }

    @Test func aCalmDryDayIsTheStandardAtmosphere() throws {
        // Calm is the standard, dry and still: its air at sea level and 3 km up is the standard's to 1e-4.
        let calm = try preset("calm")
        #expect(calm.wind.speed10 == 0 && calm.gusts == nil && calm.relativeHumidity == 0)
        for height in [0.0, 3000] {
            let (air, standard) = (calm.air(at: height), WorldAtmosphere.standard.at(height))
            for (ours, theirs) in [(air.pressure, standard.pressure), (air.temperature, standard.temperature), (air.density, standard.density),
                                   (air.speedOfSound, standard.speedOfSound), (air.viscosity, standard.viscosity)] {
                #expect(abs(ours / theirs - 1) < 1e-4, "\(height) m: \(ours) against \(theirs)")
            }
        }
    }

    @Test func warmerAirThinsSlowerWithHeight() throws {
        // On a hot day 20 K over the standard at 1010 hPa the air 3 km up is the troposphere's balance from there: T = 308.15 − 0.0065 H
        // and p = 101 000 (T / 308.15)^(g M / R L), H the geopotential height; above the standard's pressure there, the warm column
        // being taller.
        let heat = try preset("heat"), geometric = 3000.0
        let height = 6_356_766 * geometric / (6_356_766 + geometric), temperature = 308.15 - 0.0065 * height
        let pressure = 101_000 * pow(temperature / 308.15, 9.80665 * 0.0289644 / (8.31432 * 0.0065))
        let air = heat.air(at: geometric)
        #expect(abs(air.temperature - temperature) < 1e-9 && abs(air.pressure / pressure - 1) < 1e-12, "\(air)")
        #expect(air.pressure > WorldAtmosphere.standard.at(geometric).pressure * 101_000 / 101_325)
    }

    @Test func thePresetsSetTheirAirWindAndGusts() throws {
        // Heat thins the air and frost thickens it; damp air is lighter than the same air dry; the windier presets carry the
        // specification's light, moderate and severe gusts.
        let (calm, heat, frost, tropics) = (try preset("calm"), try preset("heat"), try preset("frost"), try preset("tropics"))
        #expect(heat.air(at: 0).density < calm.air(at: 0).density && frost.air(at: 0).density > calm.air(at: 0).density)
        #expect(abs(heat.air(at: 0).temperature - 308.15) < 1e-9 && abs(frost.air(at: 0).temperature - 248.15) < 1e-9)
        var dry = tropics
        dry.relativeHumidity = 0
        #expect(tropics.air(at: 0).density < dry.air(at: 0).density && tropics.air(at: 0).speedOfSound > dry.air(at: 0).speedOfSound)
        #expect(try preset("breezy").gusts == .light && preset("windy").gusts == .moderate && preset("storm").gusts == .severe)
        #expect(try preset("breezy").wind.speed10 < preset("windy").wind.speed10 && preset("windy").wind.speed10 < preset("storm").wind.speed10)
        // Every one has its own name and a Russian title, and humidity between nought and one.
        let names = WorldWeather.presets.map(\.name)
        #expect(Set(names).count == names.count && WorldWeather.presets.allSatisfy { !$0.title.isEmpty && (0...1).contains($0.relativeHumidity) })
    }
}
