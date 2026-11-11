import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// An edge of a flat sheet bent up or down, built with FreeCAD. The sheet is 100 × 60 × 2 mm with its corner at the origin. A flange
/// adds a bend, a sector of an annulus (θ/2 × ((r + t)² − r²) in section), and a straight wall t × h, each as long as the line it is
/// bent along; the tests measure against that.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADFlangeTests {
    private let sheet = CADFeature.box("sheet", size: [100, 60, 2])
    private let thickness = 2.0

    private func cubicMillimetres(_ result: CADResult) -> Double { result.volume * 1e9 }

    private func added(angle degrees: Double = 90, radius r: Double = 2, height h: Double = 20, along length: Double) -> Double {
        ((degrees * Double.pi / 180) / 2 * (2 * r * thickness + thickness * thickness) + h * thickness) * length
    }

    private func front(
        height: CADValue = 20, radius: CADValue? = 2, angle: CADValue? = nil, toward: String = "top", id: String = "bent", base: String = "sheet"
    ) -> CADFeature {
        .flange(id, base: base, from: [0, 0, 0], to: [100, 0, 0], toward: toward, height: height, radius: radius, angle: angle)
    }

    private func millimetres(_ result: CADResult) -> (low: SIMD3<Double>, high: SIMD3<Double>) { (result.bounds.min * 1000, result.bounds.max * 1000) }

    private func refused(_ recipe: CADRecipe, _ engine: CADEngine) async throws -> String {
        do {
            _ = try await engine.run(recipe)
        } catch let CADError.feature(_, _, message) {
            return message
        }
        Issue.record("the flange was built")
        return ""
    }

    @Test func theFrontEdgeBentUpAddsABendAndAWallAndTheSheetStaysAsDrawn() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [sheet, front()]))
        #expect(abs(cubicMillimetres(result) - (12000 + added(along: 100))) < 1e-3, "\(cubicMillimetres(result)) mm3")
        #expect(result.solids == 1)
        // The bend takes r + t = 4 mm beyond the edge; the wall stands t + r + h = 24 mm above the underside.
        let box = millimetres(result)
        #expect(abs(box.low.x) < 1e-6 && abs(box.high.x - 100) < 1e-6 && abs(box.low.y + 4) < 1e-6 && abs(box.high.y - 60) < 1e-6, "\(box)")
        #expect(abs(box.low.z) < 1e-6 && abs(box.high.z - 24) < 1e-6, "\(box)")
        let step = try #require(result.steps.last)
        #expect(step.kind == "flange" && step.base == "sheet")
        await engine.stop()
    }

    @Test func anAngleOtherThanARightAngleLeansTheWall() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [sheet, front(angle: 45)]))
        #expect(abs(cubicMillimetres(result) - (12000 + added(angle: 45, along: 100))) < 1e-3, "\(cubicMillimetres(result)) mm3")
        // The wall's far corners: across, (r + t) sin a + h cos a beyond the edge; up, t + r - r cos a + h sin a above the underside.
        let a = Double.pi / 4
        let box = millimetres(result)
        #expect(abs(box.low.y + (4 * sin(a) + 20 * cos(a))) < 1e-3 && abs(box.high.z - (4 - 2 * cos(a) + 20 * sin(a))) < 1e-3, "\(box)")
        await engine.stop()
    }

    @Test func aFlangeGoesDownOrOverAnyEdgeOfTheSheet() async throws {
        let engine = CADEngine()
        let down = try await engine.run(CADRecipe(features: [sheet, front(toward: "bottom")]))
        let low = millimetres(down)
        #expect(abs(cubicMillimetres(down) - (12000 + added(along: 100))) < 1e-3 && abs(low.low.z + 22) < 1e-6 && abs(low.high.z - 2) < 1e-6, "\(low)")
        let left = CADFeature.flange("bent", base: "sheet", from: [0, 0, 0], to: [0, 60, 0], toward: "top", height: 20, radius: 2)
        let aside = try await engine.run(CADRecipe(features: [sheet, left]))
        #expect(abs(cubicMillimetres(aside) - (12000 + added(along: 60))) < 1e-3, "\(cubicMillimetres(aside)) mm3")
        #expect(abs(millimetres(aside).low.x + 4) < 1e-6, "\(millimetres(aside))")
        // The line may be drawn either way along the edge, and at any height: the bend lands on the sheet.
        let back = CADFeature.flange("bent", base: "sheet", from: [100, 60, 50], to: [0, 60, 50], toward: "top", height: 20, radius: 2)
        let behind = try await engine.run(CADRecipe(features: [sheet, back]))
        #expect(abs(cubicMillimetres(behind) - (12000 + added(along: 100))) < 1e-3 && abs(millimetres(behind).high.y - 64) < 1e-6, "\(millimetres(behind))")
        await engine.stop()
    }

    @Test func theRadiusIsTheThicknessWhenNoneIsGiven() async throws {
        let engine = CADEngine()
        let given = try await engine.run(CADRecipe(features: [sheet, front(radius: 2)]))
        let none = try await engine.run(CADRecipe(features: [sheet, front(radius: nil)]))
        #expect(abs(cubicMillimetres(none) - cubicMillimetres(given)) < 1e-9, "\(cubicMillimetres(none)) against \(cubicMillimetres(given))")
        await engine.stop()
    }

    @Test func aBendPastARightAngleTurnsTheWallBackOverTheSheetUpToAHem() async throws {
        let engine = CADEngine()
        for angle in [135.0, 180] {
            let result = try await engine.run(CADRecipe(features: [sheet, front(angle: .number(angle))]))
            #expect(abs(cubicMillimetres(result) - (12000 + added(angle: angle, along: 100))) < 1e-3, "\(angle): \(cubicMillimetres(result)) mm3")
        }
        // A hem folds the wall flat above the sheet with a gap of two radii: the bend reaches r + t out, the wall 2 t + 2 r up.
        let hem = try await engine.run(CADRecipe(features: [sheet, front(angle: 180)]))
        let box = millimetres(hem)
        #expect(abs(box.low.y + 4) < 1e-6 && abs(box.high.z - 8) < 1e-6 && hem.solids == 1, "\(box)")
        await engine.stop()
    }

    @Test func aWallThatRunsIntoTheSolidItBendsFromIsRefused() async throws {
        let engine = CADEngine()
        let back = CADFeature.flange("back", base: "sheet", from: [0, 60, 0], to: [100, 60, 0], toward: "top", height: 20, radius: 2)
        // Leaning back over the sheet, ten degrees short of a fold, a wall of 100 mm reaches across to the one at the back.
        let long = CADFeature.flange("long", base: "back", from: [0, 0, 0], to: [100, 0, 0], toward: "top", height: 100, radius: 2, angle: 170)
        let message = try await refused(CADRecipe(features: [sheet, back, long]), engine)
        #expect(message.contains("runs into the solid it bends from"), "\(message)")
        await engine.stop()
    }

    @Test func aLineShorterThanTheEdgeBendsATab() async throws {
        let engine = CADEngine()
        let tab = CADFeature.flange("bent", base: "sheet", from: [20, 0, 0], to: [60, 0, 0], toward: "top", height: 20, radius: 2)
        let result = try await engine.run(CADRecipe(features: [sheet, tab]))
        #expect(abs(cubicMillimetres(result) - (12000 + added(along: 40))) < 1e-3 && result.solids == 1, "\(cubicMillimetres(result)) mm3")
        await engine.stop()
    }

    @Test func fourFlangesMakeATrayInOnePiece() async throws {
        let engine = CADEngine()
        let tray = CADRecipe(features: [
            sheet, front(id: "f1"),
            .flange("f2", base: "f1", from: [0, 60, 0], to: [100, 60, 0], toward: "top", height: 20, radius: 2),
            .flange("f3", base: "f2", from: [0, 0, 0], to: [0, 60, 0], toward: "top", height: 20, radius: 2),
            .flange("f4", base: "f3", from: [100, 0, 0], to: [100, 60, 0], toward: "top", height: 20, radius: 2),
        ])
        let result = try await engine.run(tray)
        #expect(abs(cubicMillimetres(result) - (12000 + 2 * added(along: 100) + 2 * added(along: 60))) < 1e-2, "\(cubicMillimetres(result)) mm3")
        let box = millimetres(result)
        #expect(result.solids == 1 && abs(box.low.x + 4) < 1e-6 && abs(box.high.x - 104) < 1e-6 && abs(box.low.y + 4) < 1e-6 && abs(box.high.y - 64) < 1e-6, "\(box)")
        await engine.stop()
    }

    @Test func aSlantedEdgeOfAnOutlineIsBentAlongItsOwnLength() async throws {
        let engine = CADEngine()
        let outline = CADSketch.polygon([[0, 0], [100, 0], [80, 50], [20, 50]])
        let slanted = CADFeature.flange("bent", base: "plate", from: [100, 0, 0], to: [80, 50, 0], toward: "top", height: 15, radius: 3)
        let result = try await engine.run(CADRecipe(features: [.pad("plate", sketch: outline, distance: 2), slanted]))
        let edge = hypot(20.0, 50)
        #expect(abs(cubicMillimetres(result) - (8000 + added(radius: 3, height: 15, along: edge))) < 1e-2 && result.solids == 1, "\(cubicMillimetres(result)) mm3")
        await engine.stop()
    }

    @Test func aFormulaMaySetTheHeightTheRadiusAndAPoint() async throws {
        let engine = CADEngine()
        var recipe = CADRecipe(features: [
            sheet, .flange("bent", base: "sheet", from: [0, 0, 0], to: ["w", 0, 0], toward: "top", height: "h * 2", radius: "t"),
        ])
        recipe.parameters = ["w": 100, "h": 10, "t": 2]
        let result = try await engine.run(recipe)
        #expect(abs(cubicMillimetres(result) - (12000 + added(along: 100))) < 1e-3, "\(cubicMillimetres(result)) mm3")
        await engine.stop()
    }

    @Test func aLineThatIsNotAnEdgeOfTheSheetIsRefused() async throws {
        let engine = CADEngine()
        let across = CADFeature.flange("bent", base: "sheet", from: [0, 10, 0], to: [100, 10, 0], toward: "top", height: 20, radius: 2)
        let inside = try await refused(CADRecipe(features: [sheet, across]), engine)
        #expect(inside.contains("not along an edge of the sheet"), "\(inside)")
        let away = CADFeature.flange("bent", base: "sheet", from: [0, -10, 0], to: [100, -10, 0], toward: "top", height: 20, radius: 2)
        let outside = try await refused(CADRecipe(features: [sheet, away]), engine)
        #expect(outside.contains("not along an edge of the sheet"), "\(outside)")
        await engine.stop()
    }

    @Test func aLineAlongTheWayTheWallRisesOrWithoutLengthIsRefused() async throws {
        let engine = CADEngine()
        let upright = CADFeature.flange("bent", base: "sheet", from: [0, 0, 0], to: [0, 0, 50], toward: "top", height: 20, radius: 2)
        let along = try await refused(CADRecipe(features: [sheet, upright]), engine)
        #expect(along.contains("square to toward"), "\(along)")
        let point = CADFeature.flange("bent", base: "sheet", from: [10, 0, 0], to: [10, 0, 0], toward: "top", height: 20, radius: 2)
        let none = try await refused(CADRecipe(features: [sheet, point]), engine)
        #expect(none.contains("no length"), "\(none)")
        await engine.stop()
    }

    @Test func anAngleAHeightOrARadiusOutOfRangeIsRefusedWithItsNumber() async throws {
        let engine = CADEngine()
        for (step, words) in [
            (front(angle: 0), "angle must be more than 0 and at most 180"), (front(angle: 181), "angle must be more than 0 and at most 180"),
            (front(height: 0), "height must be more than 0"), (front(radius: -1), "radius must be more than 0"),
        ] {
            let message = try await refused(CADRecipe(features: [sheet, step]), engine)
            #expect(message.contains(words), "\(words): \(message)")
        }
        await engine.stop()
    }
}
