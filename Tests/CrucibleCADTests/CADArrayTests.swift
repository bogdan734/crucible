import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A solid repeated along a line or round an axis, built with FreeCAD. The solid is a hole of radius 2 mm through a plate
/// 60 × 30 × 10 mm, at (40, 15) unless a test moves it.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADArrayTests {
    private static let one = Double.pi * 2 * 2 * 10  // mm³ of one hole
    /// The bounds are taken from the mesh (0.05 mm off a true circle at most), so a curved extreme is reached to within that.
    private static let reach = 5e-5

    private func recipe(_ array: CADFeature, parameters: [String: CADValue] = [:], hole: [CADValue] = [40, 15, 0]) -> CADRecipe {
        CADRecipe(
            parameters: parameters,
            features: [.box("plate", size: [60, 30, 10]), .cylinder("hole", radius: 2, height: 10, at: hole), array])
    }

    private func cut(_ array: CADFeature, parameters: [String: CADValue] = [:], hole: [CADValue] = [40, 15, 0]) -> CADRecipe {
        var plate = recipe(array, parameters: parameters, hole: hole)
        plate.features.append(.cut("part", base: "plate", tool: array.id))
        return plate
    }

    @Test func aRowOfHolesIsCutAtItsSteps() async throws {
        let engine = CADEngine()
        let result = try await engine.run(cut(.linearArray("row", base: "hole", count: 4, step: [-10, 0, 0])))
        #expect(abs(result.volume - (60 * 30 * 10 - 4 * Self.one) / 1e9) < 1e-14)
        #expect(result.valid && result.faces == 6 + 4, "the six sides of the plate and the wall of each hole")
        await engine.stop()
    }

    @Test func holesOnACircleAreSpacedEvenlyAroundTheAxis() async throws {
        let engine = CADEngine()
        var ring = recipe(.circularArray("ring", base: "hole", count: 6, axis: "z", at: [30, 15, 0]))
        ring.result = "ring"
        let result = try await engine.run(ring)
        // Copies at 0, 60, …, 300 degrees, 10 mm from the axis, each 2 mm in radius.
        let reach = 10 * sin(Double.pi / 3) + 2
        #expect(abs(result.volume - 6 * Self.one / 1e9) < 1e-14, "the copies do not touch, so none is lost")
        #expect(abs(result.bounds.min.x - 0.018) < Self.reach && abs(result.bounds.max.x - 0.042) < Self.reach)
        #expect(abs(result.bounds.min.y - (15 - reach) / 1000) < Self.reach && abs(result.bounds.max.y - (15 + reach) / 1000) < Self.reach)
        await engine.stop()
    }

    @Test func aPartOfACircleSpacesTheCopiesOverTheAngleFromTheFirstToTheLast() async throws {
        let engine = CADEngine()
        var arc = recipe(.circularArray("arc", base: "hole", count: 3, axis: "z", at: [30, 15, 0], angle: 180))
        arc.result = "arc"
        let result = try await engine.run(arc)
        // At 0, 90 and 180 degrees: (40, 15), (30, 25), (20, 15).
        #expect(abs(result.bounds.min.x - 0.018) < Self.reach && abs(result.bounds.max.x - 0.042) < Self.reach)
        #expect(abs(result.bounds.min.y - 0.013) < Self.reach && abs(result.bounds.max.y - 0.027) < Self.reach)
        await engine.stop()
    }

    @Test func copiesThatOverlapAreOneSolid() async throws {
        let engine = CADEngine()
        let row = CADRecipe(features: [.box("b", size: [10, 10, 10]), .linearArray("row", base: "b", count: 3, step: [6, 0, 0])])
        let result = try await engine.run(row)
        #expect(abs(result.volume - 22 * 10 * 10 / 1e9) < 1e-14 && result.valid)
        #expect(result.faces == 6, "merged into one block, not three")
        await engine.stop()
    }

    @Test func aCountOfOneIsTheSolidItselfAndFormulasSetTheCountAndTheStep() async throws {
        let engine = CADEngine()
        let once = try await engine.run(cut(.linearArray("row", base: "hole", count: 1, step: [-10, 0, 0])))
        #expect(abs(once.volume - (60 * 30 * 10 - Self.one) / 1e9) < 1e-14)
        let formulas = cut(.linearArray("row", base: "hole", count: "n", step: ["-pitch", 0, 0]), parameters: ["n": 3, "pitch": 12])
        let result = try await engine.run(formulas)
        #expect(abs(result.volume - (60 * 30 * 10 - 3 * Self.one) / 1e9) < 1e-14)
        await engine.stop()
    }

    @Test func aCountThatIsNotAWholeNumberFrom1To200IsRefused() async throws {
        let engine = CADEngine()
        for count in [0.0, 2.5, 201] {
            do {
                _ = try await engine.run(cut(.linearArray("row", base: "hole", count: .number(count), step: [-10, 0, 0])))
                Issue.record("a count of \(count) was built")
            } catch let CADError.feature(index, name, message) {
                #expect(index == 2 && name == "row" && message.hasPrefix("count must be a whole number from 1 to 200"), "\(message)")
            }
        }
        await engine.stop()
    }

    @Test func anAxisThatIsNoneOfXYZIsRefused() async throws {
        let engine = CADEngine()
        do {
            _ = try await engine.run(cut(.circularArray("ring", base: "hole", count: 3, axis: "q")))
            Issue.record("an axis q was accepted")
        } catch let CADError.feature(_, name, message) {
            #expect(name == "ring" && message.hasPrefix("axis must be x, y or z"), "\(message)")
        }
        await engine.stop()
    }
}
