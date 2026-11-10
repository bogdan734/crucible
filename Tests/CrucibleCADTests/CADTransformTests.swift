import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A solid moved and turned, built with FreeCAD. The block is 10 × 20 × 30 mm with its corner at (1, 2, 3).
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADTransformTests {
    private func after(_ step: CADFeature) -> CADRecipe {
        CADRecipe(features: [.box("block", size: [10, 20, 30], at: [1, 2, 3]), step])
    }

    private func millimetres(_ result: CADResult) -> (low: SIMD3<Double>, high: SIMD3<Double>) {
        (result.bounds.min * 1000, result.bounds.max * 1000)
    }

    private func close(_ found: SIMD3<Double>, _ wanted: SIMD3<Double>) -> Bool { abs(found.x - wanted.x) < 1e-6 && abs(found.y - wanted.y) < 1e-6 && abs(found.z - wanted.z) < 1e-6 }

    @Test func aMovedSolidKeepsItsVolumeAndItsBoxMovesByTheStep() async throws {
        let engine = CADEngine()
        let result = try await engine.run(after(.move("moved", base: "block", step: [5, -7, 100])))
        let box = millimetres(result)
        #expect(abs(result.volume * 1e9 - 6000) < 1e-6 && result.solids == 1)
        #expect(close(box.low, [6, -5, 103]) && close(box.high, [16, 15, 133]), "\(box)")
        let step = try #require(result.steps.last)
        #expect(step.kind == "move" && step.base == "block" && abs(step.volume - (step.baseVolume ?? 0)) < 1e-15)
        await engine.stop()
    }

    @Test func aStepMayBeAFormula() async throws {
        let engine = CADEngine()
        var recipe = after(.move("moved", base: "block", step: ["w", 0, 0]))
        recipe.parameters = ["w": 10]
        let box = millimetres(try await engine.run(recipe))
        #expect(close(box.low, [11, 2, 3]), "\(box)")
        await engine.stop()
    }

    @Test func aQuarterTurnAboutZThroughTheOriginSwingsTheBoxToTheLeft() async throws {
        let engine = CADEngine()
        // Counterclockwise seen from +z: (x, y) goes to (-y, x), so x spans -22 to -2 and y spans 1 to 11.
        let result = try await engine.run(after(.rotate("turned", base: "block", axis: "z", angle: 90)))
        let box = millimetres(result)
        #expect(close(box.low, [-22, 1, 3]) && close(box.high, [-2, 11, 33]), "\(box)")
        #expect(abs(result.volume * 1e9 - 6000) < 1e-6)
        await engine.stop()
    }

    @Test func theAxisMayPassThroughAPoint() async throws {
        let engine = CADEngine()
        // Half a turn about the vertical line through the middle of the block's footprint leaves the block where it was.
        let half = try await engine.run(after(.rotate("turned", base: "block", axis: "z", angle: 180, at: [6, 12, 0])))
        let box = millimetres(half)
        #expect(close(box.low, [1, 2, 3]) && close(box.high, [11, 22, 33]), "\(box)")
        // A quarter turn about the x axis through y = 2, z = 3, the block's own edge: y spans -28 to 2 and z spans 3 to 23.
        let edge = try await engine.run(after(.rotate("turned", base: "block", axis: "x", angle: 90, at: [0, 2, 3])))
        let swung = millimetres(edge)
        #expect(close(swung.low, [1, 2 - 30, 3]) && close(swung.high, [11, 2, 3 + 20]), "\(swung)")
        await engine.stop()
    }

    @Test func aTurnThroughAnyAngleKeepsTheVolumeAndTheBoxIsThatOfTheTurnedCorners() async throws {
        let engine = CADEngine()
        let result = try await engine.run(after(.rotate("tilted", base: "block", axis: "y", angle: 30)))
        // About +y the point (x, z) goes to (x cos a + z sin a, z cos a - x sin a).
        let a = Double.pi / 6
        var xs: [Double] = [], zs: [Double] = []
        for x in [1.0, 11.0] {
            for z in [3.0, 33.0] {
                xs.append(x * cos(a) + z * sin(a))
                zs.append(z * cos(a) - x * sin(a))
            }
        }
        let box = millimetres(result)
        #expect(abs(result.volume * 1e9 - 6000) < 1e-3, "\(result.volume * 1e9)")
        #expect(abs(box.low.x - xs.min()!) < 1e-3 && abs(box.high.x - xs.max()!) < 1e-3, "\(box)")
        #expect(abs(box.low.z - zs.min()!) < 1e-3 && abs(box.high.z - zs.max()!) < 1e-3, "\(box)")
        #expect(abs(box.low.y - 2) < 1e-6 && abs(box.high.y - 22) < 1e-6)
        await engine.stop()
    }

    @Test func theSolidItNamesStaysWhereItWasForTheStepsThatUseItToo() async throws {
        let engine = CADEngine()
        // The block and its moved copy do not touch: two solids, 12000 mm3, and the box spans both.
        let recipe = CADRecipe(features: [
            .box("block", size: [10, 20, 30]), .move("copy", base: "block", step: [30, 0, 0]), .union("both", base: "block", tool: "copy"),
        ])
        let result = try await engine.run(recipe)
        let box = millimetres(result)
        #expect(result.solids == 2 && abs(result.volume * 1e9 - 12000) < 1e-6 && close(box.high, [40, 20, 30]), "\(result.solids) solids, \(box)")
        await engine.stop()
    }

    @Test func anAxisThatIsNoneOfXYZIsRefused() async throws {
        let engine = CADEngine()
        do {
            _ = try await engine.run(after(.rotate("turned", base: "block", axis: "q", angle: 10)))
            Issue.record("q is no axis")
        } catch let CADError.feature(_, name, message) {
            #expect(name == "turned" && message.contains("axis must be x, y or z"), "\(message)")
        }
        await engine.stop()
    }
}
