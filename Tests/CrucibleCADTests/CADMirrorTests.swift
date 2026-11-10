import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A solid joined to its mirror image, built with FreeCAD. The half is a block 10 × 20 × 30 mm unless a test moves it.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADMirrorTests {
    private func mirrored(axis: String, at: [CADValue]? = nil, half: [CADValue] = [0, 0, 0]) -> CADRecipe {
        CADRecipe(features: [.box("half", size: [10, 20, 30], at: half), .mirror("whole", base: "half", axis: axis, at: at)])
    }

    @Test func halfABlockMirroredAcrossItsFaceIsTheWholeBlockWhicheverTheAxis() async throws {
        let engine = CADEngine()
        for (axis, reach) in [("x", [0.01, 0, 0]), ("y", [0, 0.02, 0]), ("z", [0, 0, 0.03])] as [(String, SIMD3<Double>)] {
            let result = try await engine.run(mirrored(axis: axis))
            #expect(abs(result.volume * 1e9 - 12000) < 1e-3, "\(axis): \(result.volume * 1e9) mm3")
            #expect(result.solids == 1 && result.faces == 6, "the faces that meet are one: \(result.faces)")
            // The block spans 0 to 10, 20 and 30 mm; the whole of it spans the same on the other side of the plane too.
            let size = result.bounds.max - result.bounds.min - ([0.01, 0.02, 0.03] + reach)
            #expect(abs(size.x) < 1e-9 && abs(size.y) < 1e-9 && abs(size.z) < 1e-9, "\(axis): \(result.bounds)")
        }
        await engine.stop()
    }

    @Test func thePlaneIsThroughAtAndSquareToTheAxis() async throws {
        let engine = CADEngine()
        let result = try await engine.run(mirrored(axis: "x", at: [10, 0, 0], half: [10, 0, 0]))
        #expect(abs(result.bounds.min.x) < 1e-9 && abs(result.bounds.max.x - 0.02) < 1e-9, "\(result.bounds)")
        #expect(result.solids == 1 && abs(result.volume * 1e9 - 12000) < 1e-3)
        await engine.stop()
    }

    @Test func aFormulaMayPlaceThePlane() async throws {
        let engine = CADEngine()
        var recipe = mirrored(axis: "x", at: ["w", 0, 0], half: [10, 0, 0])
        recipe.parameters = ["w": 10]
        let result = try await engine.run(recipe)
        #expect(abs(result.bounds.min.x) < 1e-9 && abs(result.bounds.max.x - 0.02) < 1e-9, "\(result.bounds)")
        await engine.stop()
    }

    @Test func aHalfAwayFromThePlaneLeavesTwoSolids() async throws {
        let engine = CADEngine()
        let result = try await engine.run(mirrored(axis: "x", half: [5, 0, 0]))
        #expect(result.solids == 2 && abs(result.volume * 1e9 - 12000) < 1e-3, "\(result.solids) solids, \(result.volume * 1e9) mm3")
        await engine.stop()
    }

    @Test func aSolidThatIsSymmetricAlreadyGainsNothing() async throws {
        let engine = CADEngine()
        let result = try await engine.run(mirrored(axis: "x", half: [-5, 0, 0]))
        #expect(abs(result.volume * 1e9 - 6000) < 1e-3 && result.solids == 1, "\(result.volume * 1e9) mm3")
        let step = try #require(result.steps.last)
        #expect(step.kind == "mirror" && step.base == "half" && abs(step.volume - (step.baseVolume ?? 0)) < 1e-15)
        await engine.stop()
    }

    @Test func anAxisThatIsNoneOfXYZIsRefused() async throws {
        let engine = CADEngine()
        do {
            _ = try await engine.run(mirrored(axis: "q"))
            Issue.record("q is no axis")
        } catch let CADError.feature(_, name, message) {
            #expect(name == "whole" && message.contains("axis must be x, y or z"), "\(message)")
        }
        await engine.stop()
    }
}
