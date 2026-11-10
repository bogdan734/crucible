import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// What each step of a recipe made, read back from the solid after the step: the volume and the size a model is checked by.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADStepsTests {
    @Test func everyStepReportsTheSolidItMadeAndTheSolidItWorkedOn() async throws {
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .box("plate", size: [40, 20, 10]),
                .cylinder("bore", radius: 4, height: 10, at: [20, 10, 0]),
                .cut("part", base: "plate", tool: "bore"),
            ]))
        #expect(result.steps.map(\.id) == ["plate", "bore", "part"] && result.steps.map(\.kind) == ["box", "cylinder", "cut"])
        let plate = 40 * 20 * 10 / 1e9
        let drilled = (40 * 20 * 10 - Double.pi * 16 * 10) / 1e9
        #expect(abs(result.steps[0].volume - plate) < 1e-14 && result.steps[0].size == [0.04, 0.02, 0.01])
        #expect(abs(result.steps[1].volume - Double.pi * 16 * 10 / 1e9) < 1e-14 && result.steps[1].size == [0.008, 0.008, 0.01])
        #expect(abs(result.steps[2].volume - drilled) < 1e-14 && result.steps[2].size == [0.04, 0.02, 0.01])
        #expect(result.steps.map(\.base) == [nil, nil, "plate"], "\(result.steps.map(\.base))")
        #expect(result.steps[2].baseVolume.map { abs($0 - plate) < 1e-14 } == true, "\(String(describing: result.steps[2].baseVolume))")
        #expect(result.solids == 1)
        await engine.stop()
    }

    @Test func aCutThatMissesLeavesTheVolumeOfItsBase() async throws {
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .box("plate", size: [40, 20, 10]),
                .cylinder("bore", radius: 4, height: 10, at: [200, 10, 0]),
                .cut("part", base: "plate", tool: "bore"),
            ]))
        let cut = try #require(result.steps.last)
        let before = try #require(cut.baseVolume)
        #expect(abs(cut.volume - before) <= 1e-9 * before, "a cut that touches nothing removes nothing: \(cut)")
        await engine.stop()
    }

    @Test func solidsThatDoNotTouchAreCountedApart() async throws {
        let engine = CADEngine()
        let apart = try await engine.run(
            CADRecipe(features: [
                .box("one", size: [10, 10, 10]), .box("two", size: [10, 10, 10], at: [50, 0, 0]), .union("both", base: "one", tool: "two"),
            ]))
        #expect(apart.solids == 2 && abs(apart.volume - 2e-6) < 1e-14, "\(apart.solids) solids, \(apart.volume) m3")
        let touching = try await engine.run(
            CADRecipe(features: [
                .box("one", size: [10, 10, 10]), .box("two", size: [10, 10, 10], at: [5, 0, 0]), .union("both", base: "one", tool: "two"),
            ]))
        #expect(touching.solids == 1)
        await engine.stop()
    }

    @Test func aPadJoinedToABaseNamesItAndAnArrayNamesItsSource() async throws {
        let engine = CADEngine()
        let sketch = CADSketch.rectangle(width: 10, height: 10)
        let result = try await engine.run(
            CADRecipe(features: [
                .pad("base", sketch: sketch, distance: 5),
                .pad("lid", sketch: sketch, distance: 5, base: "base"),
                .linearArray("row", base: "lid", count: 3, step: [20, 0, 0]),
            ]))
        #expect(result.steps.map(\.base) == [nil, "base", "lid"], "\(result.steps.map(\.base))")
        await engine.stop()
    }
}
