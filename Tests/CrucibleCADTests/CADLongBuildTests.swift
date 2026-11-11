import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Recipes of hundreds of steps: their replies are longer than a pipe gives at once, and the engine puts them together.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADLongBuildTests {
    /// `count` boxes one beside the other, each its own step; `width` makes the recipe a new one for the engine's cache.
    private func row(_ count: Int, width: Double) -> CADRecipe {
        CADRecipe(features: (0..<count).map { .box("b\($0)", size: [.number(width), 5, 5], at: [.number(Double($0) * (width + 1)), 0, 0]) })
    }

    @Test(.timeLimit(.minutes(2))) func theReplyOfALongRecipeComesWholeEveryTime() async throws {
        let engine = CADEngine()
        for round in 0..<12 {
            let result = try await engine.run(row(600, width: 10 + Double(round)))
            #expect(result.steps.count == 600, "round \(round): \(result.steps.count) steps")
            #expect(result.steps.last?.id == "b599")
        }
        await engine.stop()
    }
}
