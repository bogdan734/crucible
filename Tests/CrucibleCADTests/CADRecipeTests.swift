import Foundation
import Testing

@testable import CrucibleCAD

@Suite struct CADRecipeTests {
    let bracket = CADRecipe(
        parameters: ["wall": 2, "width": "wall * 20", "height": "width / 4 + 1"],
        features: [.pad("plate", sketch: .rectangle(width: "width", height: "height"), distance: "wall * 5")])

    @Test func formulasResolveToNumbers() throws {
        let resolver = try CADResolver(parameters: bracket.parameters)
        #expect(resolver.values == ["wall": 2, "width": 40, "height": 11])
        #expect(try resolver.evaluate("-(width - 10) * 2") == -60)
        #expect(try resolver.evaluate("height / 4") == 2.75)
    }

    @Test func theEngineGetsNumbersOnly() throws {
        let json = try bracket.resolvedJSON()
        let text = String(decoding: try JSONSerialization.data(withJSONObject: json), as: UTF8.self)
        #expect(!text.contains("wall *"))
        #expect(text.contains("\"distance\":10"))
    }

    @Test func aParameterLoopIsRefused() {
        #expect(throws: CADError.self) { try CADResolver(parameters: ["a": "b + 1", "b": "a + 1"]) }
    }

    @Test func anUnknownNameIsRefused() throws {
        let resolver = try CADResolver(parameters: [:])
        #expect(throws: CADError.self) { try resolver.evaluate("nothing * 2") }
    }

    @Test func roundTripsThroughJSON() throws {
        let data = try JSONEncoder().encode(bracket)
        #expect(try JSONDecoder().decode(CADRecipe.self, from: data) == bracket)
    }

    @Test func hashChangesWithAParameter() {
        var other = bracket
        other.parameters["wall"] = 3
        #expect(other.hash != bracket.hash)
        #expect(CADRecipe(parameters: bracket.parameters, features: bracket.features).hash == bracket.hash)
    }
}
