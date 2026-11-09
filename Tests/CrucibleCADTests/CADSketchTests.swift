import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

@Suite(.enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADSketchTests {
    @Test func aDimensionedRectanglePadsToAnExactBlock() async throws {
        let engine = CADEngine()
        let recipe = CADRecipe(
            parameters: ["w": 40, "h": 20, "t": "w / 4"],
            features: [.pad("block", sketch: .rectangle(width: "w", height: "h"), distance: "t")])
        let result = try await engine.run(recipe)
        #expect(abs(result.volume - 8000e-9) < 1e-14)
        #expect(result.bounds.size == [0.04, 0.02, 0.01])
        #expect(result.looseSketches.isEmpty)
        await engine.stop()
    }

    @Test func underConstrainedSketchIsReported() async throws {
        let engine = CADEngine()
        var sketch = CADSketch.rectangle(width: 40, height: 20)
        sketch.constraints.removeLast()  // the height is no longer given
        let result = try await engine.run(CADRecipe(features: [.pad("block", sketch: sketch, distance: 5)]))
        #expect(result.looseSketches == [.init(feature: "block", freedom: 1)])
        await engine.stop()
    }

    @Test func overConstrainedSketchIsRefused() async throws {
        let engine = CADEngine()
        var sketch = CADSketch.rectangle(width: 40, height: 20)
        sketch.constraints.append(.init(.distance, .init(0), value: 41))  // 40 and 41 at once
        let recipe = CADRecipe(features: [.pad("block", sketch: sketch, distance: 5)])
        do {
            _ = try await engine.run(recipe)
            Issue.record("the contradiction was accepted")
        } catch let CADError.feature(index, name, message) {
            #expect(index == 0 && name == "block")
            #expect(message.contains("over-constrained"))
        }
        await engine.stop()
    }

    @Test func roundedPlateWithABoreHasTheAnalyticVolume() async throws {
        let engine = CADEngine()
        let bore = CADSketch(
            elements: [.circle(center: [20, 10], radius: 4)],
            constraints: [.init(.radius, .init(0), value: 4), .init(.distanceX, .init(0, 3), value: 20), .init(.distanceY, .init(0, 3), value: 10)])
        let recipe = CADRecipe(features: [
            .pad("plate", sketch: .rectangle(width: 40, height: 20), distance: 10),
            .fillet("soft", base: "plate", radius: 2, edges: "vertical"),
            .pocket("part", sketch: bore, distance: 10, base: "soft"),
        ])
        let result = try await engine.run(recipe)
        let corners = 4 * 4 * (1 - Double.pi / 4)  // mm² taken off by four r = 2 roundings
        let expected = ((800 - corners) * 10 - Double.pi * 16 * 10) / 1e9
        #expect(abs(result.volume - expected) < 1e-14)
        await engine.stop()
    }

    @Test func revolvingARectangleMakesACylinder() async throws {
        let engine = CADEngine()
        let turned = CADFeature(kind: .revolve, id: "shaft", sketch: .rectangle(width: 10, height: 20), angle: 360, axis: "y")
        let result = try await engine.run(CADRecipe(features: [turned]))
        #expect(abs(result.volume - Double.pi * 100 * 20 / 1e9) < 1e-14)
        await engine.stop()
    }

    @Test func theXZPlaneExtrudesTowardMinusY() async throws {
        let engine = CADEngine()
        let sketch = CADSketch.rectangle(width: 10, height: 10, plane: .xz)
        let result = try await engine.run(CADRecipe(features: [.pad("wall", sketch: sketch, distance: 5)]))
        #expect(abs(result.bounds.min.y + 0.005) < 1e-12 && abs(result.bounds.max.y) < 1e-12)
        #expect(abs(result.bounds.max.z - 0.01) < 1e-12)
        await engine.stop()
    }
}
