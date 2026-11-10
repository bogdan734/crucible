import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Edges picked by a box as well as by a word, on a plate 40 × 30 × 10 mm with a hole of 5 mm radius through it at (20, 15). What a
/// chamfer or a fillet takes off is measured against the area of its cut times the length of its edge (Pappus for the round rim).
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADEdgeWithinTests {
    private let plateVolume = 40.0 * 30 * 10 - Double.pi * 25 * 10

    private func plate(_ step: CADFeature) -> CADRecipe {
        CADRecipe(features: [
            .box("body", size: [40, 30, 10]), .cylinder("bore", radius: 5, height: 12, at: [20, 15, -1]), .cut("plate", base: "body", tool: "bore"), step,
        ])
    }

    private func chamfer(edges: String, within: [[CADValue]]?) -> CADFeature {
        CADFeature(kind: .chamfer, id: "edged", base: "plate", distance: 1, edges: edges, within: within)
    }

    private func removed(_ result: CADResult) -> Double { plateVolume - result.volume * 1e9 }

    private let aroundTheHole: [[CADValue]] = [[14, 9, -1], [26, 21, 11]]

    @Test func aBoxAroundTheHoleLimitsTheTopEdgesToTheRimOfTheHole() async throws {
        let engine = CADEngine()
        // The triangle cut off by a chamfer of 1 mm has an area of 0.5 mm2 and its centre is a third of a millimetre from the
        // faces, so the ring of it round the hole is 2 pi (5 + 1/3) x 0.5 mm3.
        let rim = 2 * Double.pi * (5 + 1.0 / 3) * 0.5
        let result = try await engine.run(plate(chamfer(edges: "top", within: aroundTheHole)))
        #expect(abs(removed(result) - rim) < 0.01, "removed \(removed(result)) mm3, want \(rim)")
        let both = try await engine.run(plate(chamfer(edges: "all", within: aroundTheHole)))
        #expect(abs(removed(both) - 2 * rim) < 0.01, "both rims: removed \(removed(both)) mm3, want \(2 * rim)")
        await engine.stop()
    }

    @Test func aBoxRoundACornerLimitsAFilletToThatOneEdge() async throws {
        let engine = CADEngine()
        let step = CADFeature(kind: .fillet, id: "edged", radius: 4, base: "plate", edges: "vertical", within: [[-1, -1, -1], [1, 1, 11]])
        let result = try await engine.run(plate(step))
        // One vertical edge of 10 mm rounded to 4 mm takes off (1 - pi/4) 16 x 10 mm3.
        let one = (1 - Double.pi / 4) * 16 * 10
        #expect(abs(removed(result) - one) < 0.01, "removed \(removed(result)) mm3, want \(one)")
        await engine.stop()
    }

    @Test func theCornersOfTheBoxMayComeInAnyOrderAndAFormulaMayPlaceThem() async throws {
        let engine = CADEngine()
        let rim = 2 * Double.pi * (5 + 1.0 / 3) * 0.5
        let swapped = try await engine.run(plate(chamfer(edges: "top", within: [[26, 21, 11], [14, 9, -1]])))
        #expect(abs(removed(swapped) - rim) < 0.01, "\(removed(swapped))")
        var recipe = plate(chamfer(edges: "top", within: [["a", 9, -1], [26, 21, 11]]))
        recipe.parameters = ["a": 14]
        let formula = try await engine.run(recipe)
        #expect(abs(removed(formula) - rim) < 0.01, "\(removed(formula))")
        await engine.stop()
    }

    @Test func aBoxThatIsNotTwoCornersOfThreeLengthsIsRefused() async throws {
        let engine = CADEngine()
        let boxes: [[[CADValue]]] = [[[0, 0, 0]], [[0, 0], [10, 10]]]
        for within in boxes {
            do {
                _ = try await engine.run(plate(chamfer(edges: "all", within: within)))
                Issue.record("\(within) is no box")
            } catch let CADError.feature(_, name, message) {
                #expect(name == "edged" && message.contains("two opposite corners"), "\(message)")
            }
        }
        await engine.stop()
    }

    @Test func aBoxThatHoldsNoEdgeOfTheRuleIsRefused() async throws {
        let engine = CADEngine()
        do {
            _ = try await engine.run(plate(chamfer(edges: "top", within: [[100, 100, 100], [110, 110, 110]])))
            Issue.record("no edge lies in that box")
        } catch let CADError.feature(_, name, message) {
            #expect(name == "edged" && message.contains("'top'") && message.contains("within"), "\(message)")
        }
        await engine.stop()
    }
}
