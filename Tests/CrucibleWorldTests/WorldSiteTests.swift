import CrucibleCore
import Foundation
import Testing

@testable import CrucibleWorld

/// A place in the world as a component of the model: where and when it is and under what weather, and what the world is like there.
@Suite struct WorldSiteTests {
    private let degree = Double.pi / 180

    private func site(_ values: [ParamKey: ParamValue] = [:]) throws -> WorldSite {
        var registry = ComponentRegistry()
        try WorldKinds.register(in: &registry)
        let graph = try ModelGraph().applying(.add(Component(id: "site1", kind: "site", name: "Место", values: values)), registry: registry).graph
        return try WorldKinds.site(of: "site1", in: graph, registry: registry)
    }

    @Test func aSiteIsReadAsItsValues() throws {
        // The kind's own place: Kyiv, 50.45° N 30.52° E, 179 m up, at noon UT on 1 January 2026, on a calm day.
        let kyiv = try site()
        #expect(abs(kyiv.latitude - 50.45 * degree) < 1e-12 && abs(kyiv.longitude - 30.52 * degree) < 1e-12 && kyiv.height == 179)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        #expect(kyiv.date == calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 12)) && kyiv.weather.name == "calm")
        // What the world is like there: the weather's air at its height, its sun, its magnetic field and its gravity, each as its own model
        // gives it.
        let found = try kyiv.conditions()
        #expect(found.air == WorldWeather.presets[0].air(at: 179) && found.wind == WorldWeather.presets[0].wind && found.gustSigma == nil)
        #expect(found.sun == WorldSun.position(at: kyiv.date, latitude: kyiv.latitude, longitude: kyiv.longitude))
        #expect(try found.magneticField == WorldMagnetism.wmm2025.field(latitude: kyiv.latitude, longitude: kyiv.longitude, height: 179, year: 2026.0 + 0.5 / 365))
        #expect(found.gravity == WorldEllipsoid.normalGravity(latitude: kyiv.latitude, height: 179))
        // A gusty weather carries its gusts' spread 10 m up.
        let windy = try site(["weather": .choice("windy")]).conditions()
        #expect(try windy.gustSigma == WorldGusts.moderate.scales(height: 10).sigma)
    }

    @Test func outsideTheMagneticModelsYearsTheFieldIsLeftOut() throws {
        // In 1969 there is no World Magnetic Model to ask: the field is left out and said why, the rest is as ever.
        let found = try site(["year": .integer(1969), "month": .integer(7), "day": .integer(16)]).conditions()
        #expect(found.magneticField == nil && found.magneticNote?.contains("2025") == true && found.air.pressure > 0)
    }

    @Test func theFirstPlaceOfAProjectIsTheOneWithTheLowestId() throws {
        var registry = ComponentRegistry()
        try WorldKinds.register(in: &registry)
        var graph = ModelGraph()
        #expect(WorldKinds.firstSiteID(in: graph) == nil)
        for id in ["site2", "site1"] {
            graph = try graph.applying(.add(Component(id: ComponentID(id), kind: "site", name: id)), registry: registry).graph
        }
        #expect(WorldKinds.firstSiteID(in: graph) == "site1")
    }

    @Test func aDayThatIsNoDayIsRefused() {
        // 30 February is no day.
        #expect(throws: WorldKinds.Problem.self) { try site(["month": .integer(2), "day": .integer(30)]) }
    }
}
