import Foundation
import Testing

@testable import CrucibleWorld

/// Weather to start from: the air, wind and gusts near the ground that a preset sets.
@Suite struct WorldWeatherTests {
    private func preset(_ name: String) throws -> WorldWeather { try #require(WorldWeather.presets.first { $0.name == name }, "no \(name)") }

    @Test func aCalmDryDayIsTheStandardAtmosphere() throws {
        // Calm is the standard's sea level, dry and still: its air is the standard's to 1e-4.
        let calm = try preset("calm"), standard = WorldAtmosphere.standard.at(0)
        #expect(calm.wind.speed10 == 0 && calm.gusts == nil && calm.relativeHumidity == 0)
        let air = calm.air
        for (ours, theirs) in [(air.pressure, standard.pressure), (air.temperature, standard.temperature), (air.density, standard.density),
                               (air.speedOfSound, standard.speedOfSound), (air.viscosity, standard.viscosity)] {
            #expect(abs(ours / theirs - 1) < 1e-4, "\(ours) against \(theirs)")
        }
    }

    @Test func thePresetsSetTheirAirWindAndGusts() throws {
        // Heat thins the air and frost thickens it; damp air is lighter than the same air dry; the windier presets carry the
        // specification's light, moderate and severe gusts; the highland's pressure is that of some 3 km up.
        let (calm, heat, frost, tropics) = (try preset("calm"), try preset("heat"), try preset("frost"), try preset("tropics"))
        #expect(heat.air.density < calm.air.density && frost.air.density > calm.air.density)
        var dry = tropics
        dry.relativeHumidity = 0
        #expect(tropics.air.density < dry.air.density && tropics.air.speedOfSound > dry.air.speedOfSound)
        #expect(try preset("breezy").gusts == .light && preset("windy").gusts == .moderate && preset("storm").gusts == .severe)
        #expect(try preset("breezy").wind.speed10 < preset("windy").wind.speed10 && preset("windy").wind.speed10 < preset("storm").wind.speed10)
        #expect(abs(try preset("highlands").pressure - WorldAtmosphere.standard.at(3000).pressure) < 2000)
        // Every one has its own name and a Russian title, and humidity between nought and one.
        let names = WorldWeather.presets.map(\.name)
        #expect(Set(names).count == names.count && WorldWeather.presets.allSatisfy { !$0.title.isEmpty && (0...1).contains($0.relativeHumidity) })
    }
}
