import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A sheet-metal part laid flat, built with FreeCAD. The sheet is 100 × 60 × 2 mm with its corner at the origin; each flange adds a
/// strip beyond its line as long as the bend takes, angle × (radius + k × thickness), plus the straight wall.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADFlatPatternTests {
    private let sheet = CADFeature.box("sheet", size: [100, 60, 2])
    private let thickness = 2.0

    /// What the bend of a flange takes in the flat sheet, measured along its neutral line.
    private func allowance(_ degrees: Double = 90, radius: Double = 2, k: Double = CADFlatPattern.defaultK) -> Double {
        degrees * Double.pi / 180 * (radius + k * thickness)
    }

    private func front(
        height: CADValue = 20, radius: CADValue? = 2, angle: CADValue? = nil, toward: String = "top", id: String = "bent", base: String = "sheet"
    ) -> CADFeature {
        .flange(id, base: base, from: [0, 0, 0], to: [100, 0, 0], toward: toward, height: height, radius: radius, angle: angle)
    }

    /// The area inside a closed outline (shoelace).
    private func area(_ outline: [SIMD2<Double>]) -> Double {
        let pairs = zip(outline, outline.dropFirst() + outline.prefix(1))
        return abs(pairs.reduce(0) { $0 + ($1.0.x * $1.1.y - $1.1.x * $1.0.y) }) / 2
    }

    /// Equal to a thousandth of a square millimetre: the engine rounds each coordinate to a millionth of a millimetre.
    private func sameArea(_ outline: [SIMD2<Double>], _ expected: Double) -> Bool { abs(area(outline) - expected) < 1e-3 }

    private func near(_ a: SIMD2<Double>, _ b: SIMD2<Double>, within tolerance: Double = 1e-6) -> Bool { simd_length(a - b) < tolerance }

    private func refused(_ recipe: CADRecipe, _ engine: CADEngine, k: Double = CADFlatPattern.defaultK) async throws -> String {
        do {
            _ = try await engine.flatPattern(recipe, k: k)
        } catch let CADError.failed(message) {
            return message
        }
        Issue.record("the pattern was made")
        return ""
    }

    @Test func aFlangeAddsAStripAsLongAsItsBendAndItsWallAndTheBendLineLiesInTheMiddleOfTheBend() async throws {
        let engine = CADEngine()
        let pattern = try await engine.flatPattern(CADRecipe(features: [sheet, front()]))
        let strip = allowance() + 20
        #expect(abs(pattern.size.x - 100) < 1e-6 && abs(pattern.size.y - (60 + strip)) < 1e-6, "\(pattern.size)")
        #expect(near(pattern.bounds.low, [0, -strip]) && near(pattern.bounds.high, [100, 60]), "\(pattern.bounds)")
        #expect(sameArea(pattern.outline, 100 * (60 + strip)) && pattern.holes.isEmpty, "\(area(pattern.outline))")
        let bend = try #require(pattern.bends.first)
        #expect(pattern.bends.count == 1 && near(bend.from, [0, -allowance() / 2]) && near(bend.to, [100, -allowance() / 2]), "\(bend)")
        #expect(bend.angle == 90 && bend.radius == 2 && bend.raised)
        #expect(pattern.thickness == 2 && pattern.k == CADFlatPattern.defaultK)
        await engine.stop()
    }

    @Test func kMovesTheBendLineAndTheLengthOfTheStripAndNothingElse() async throws {
        let engine = CADEngine()
        for k in [0.33, 0.5] {
            let pattern = try await engine.flatPattern(CADRecipe(features: [sheet, front()]), k: k)
            #expect(abs(pattern.size.y - (60 + allowance(k: k) + 20)) < 1e-6 && pattern.k == k, "k \(k): \(pattern.size)")
            #expect(abs(pattern.bends[0].from.y + allowance(k: k) / 2) < 1e-6)
        }
        await engine.stop()
    }

    @Test func theAllowanceFollowsTheAngleAndTheRadius() async throws {
        let engine = CADEngine()
        let flat = try await engine.flatPattern(CADRecipe(features: [sheet, front(radius: 3, angle: 45)]))
        #expect(abs(flat.size.y - (60 + allowance(45, radius: 3) + 20)) < 1e-6, "\(flat.size)")
        #expect(flat.bends[0].angle == 45 && flat.bends[0].radius == 3)
        // Without a radius the bend is as wide as the sheet is thick, and the pattern says so.
        let plain = try await engine.flatPattern(CADRecipe(features: [sheet, front(radius: nil)]))
        #expect(plain.bends[0].radius == 2 && abs(plain.size.y - (60 + allowance() + 20)) < 1e-6)
        await engine.stop()
    }

    @Test func aFlangeDownBendsAwayFromTheViewerAndLeavesTheBlankWhereItWas() async throws {
        let engine = CADEngine()
        // The sheet is seen from +z whichever way its flanges bend.
        let up = try await engine.flatPattern(CADRecipe(features: [sheet, front()]))
        let down = try await engine.flatPattern(CADRecipe(features: [sheet, front(toward: "bottom")]))
        #expect(near(down.bounds.low, up.bounds.low) && near(down.bounds.high, up.bounds.high) && up.bends[0].raised && !down.bends[0].raised)
        // One of each on a sheet: the first goes toward the viewer, the second away.
        let both = CADRecipe(features: [
            sheet, front(id: "f1"), .flange("f2", base: "f1", from: [0, 60, 0], to: [100, 60, 0], toward: "bottom", height: 20, radius: 2),
        ])
        let pattern = try await engine.flatPattern(both)
        #expect(pattern.bends.map(\.raised) == [true, false] && abs(pattern.size.y - (60 + 2 * (allowance() + 20))) < 1e-6, "\(pattern.bends)")
        await engine.stop()
    }

    @Test func theHolesOfTheSheetStayHolesWhereTheyWere() async throws {
        let engine = CADEngine()
        let recipe = CADRecipe(features: [
            .box("plate", size: [100, 60, 2]), .cylinder("bore", radius: 5, height: 4, at: [30, 30, -1]), .cut("sheet", base: "plate", tool: "bore"),
            .flange("bent", base: "sheet", from: [0, 0, 0], to: [100, 0, 0], toward: "top", height: 20, radius: 2),
        ])
        let pattern = try await engine.flatPattern(recipe)
        #expect(pattern.holes == [.circle(centre: [30, 30], radius: 5)], "\(pattern.holes)")
        #expect(sameArea(pattern.outline, 100 * (60 + allowance() + 20)), "the outline does not count the hole: \(area(pattern.outline))")
        await engine.stop()
    }

    @Test func aHoleThatIsNotRoundIsAClosedLine() async throws {
        let engine = CADEngine()
        let recipe = CADRecipe(features: [
            .box("plate", size: [100, 60, 2]), .box("slot", size: [10, 6, 4], at: [20, 20, -1]), .cut("sheet", base: "plate", tool: "slot"),
            .flange("bent", base: "sheet", from: [0, 0, 0], to: [100, 0, 0], toward: "top", height: 20, radius: 2),
        ])
        let pattern = try await engine.flatPattern(recipe)
        guard case let .line(points)? = pattern.holes.first, pattern.holes.count == 1 else {
            Issue.record("expected one hole as a line: \(pattern.holes)")
            return
        }
        #expect(points.count == 5 && points.first == points.last, "\(points)")
        #expect(Set(points.map { [$0.x, $0.y] }) == [[20, 20], [30, 20], [30, 26], [20, 26]], "\(points)")
        await engine.stop()
    }

    @Test func aSheetStandingOnAnotherAxisIsLaidOutOnPaperAlongThatAxis() async throws {
        let engine = CADEngine()
        // 100 × 2 × 60 mm (x, y, z) with its flat face toward +y, seen from +y: z to the right and x up.
        let wall = CADFeature.box("wall", size: [100, 2, 60])
        let bent = CADFeature.flange("bent", base: "wall", from: [0, 0, 0], to: [100, 0, 0], toward: "back", height: 20, radius: 2)
        let pattern = try await engine.flatPattern(CADRecipe(features: [wall, bent]))
        let strip = allowance() + 20
        #expect(near(pattern.bounds.low, [-strip, 0]) && near(pattern.bounds.high, [60, 100]), "\(pattern.bounds)")
        let bend = try #require(pattern.bends.first)
        #expect(near(bend.from, [-allowance() / 2, 0]) && near(bend.to, [-allowance() / 2, 100]) && bend.raised, "\(bend)")
        await engine.stop()
    }

    /// The sheet with a wall of 20 mm bent up from each of its four edges, one after the other.
    private var tray: CADRecipe {
        CADRecipe(features: [
            sheet, front(id: "f1"),
            .flange("f2", base: "f1", from: [0, 60, 0], to: [100, 60, 0], toward: "top", height: 20, radius: 2),
            .flange("f3", base: "f2", from: [0, 0, 0], to: [0, 60, 0], toward: "top", height: 20, radius: 2),
            .flange("f4", base: "f3", from: [100, 0, 0], to: [100, 60, 0], toward: "top", height: 20, radius: 2),
        ])
    }

    @Test func aTrayLaidFlatIsACrossWithAGapAtEachCorner() async throws {
        let engine = CADEngine()
        let pattern = try await engine.flatPattern(tray)
        let strip = allowance() + 20
        #expect(abs(pattern.size.x - (100 + 2 * strip)) < 1e-6 && abs(pattern.size.y - (60 + 2 * strip)) < 1e-6, "\(pattern.size)")
        #expect(sameArea(pattern.outline, 6000 + 2 * 100 * strip + 2 * 60 * strip), "\(area(pattern.outline))")
        #expect(pattern.outline.count == 13, "twelve corners and the first again: \(pattern.outline.count)")
        #expect(pattern.bends.count == 4 && Set(pattern.bends.map { Int((simd_length($0.to - $0.from)).rounded()) }) == [100, 60])
        await engine.stop()
    }

    @Test func aPatternGoesOnPaperWithEachOfItsBendsAndItsSizes() async throws {
        let engine = CADEngine()
        let sheet = try CADSheet(try await engine.flatPattern(tray), title: "Tray, flat pattern")
        let strip = allowance() + 20
        #expect(sheet.dimensions == [CADSheet.written(100 + 2 * strip), CADSheet.written(60 + 2 * strip)], "\(sheet.dimensions)")
        let bends = sheet.items.filter { if case .polyline(_, .bend) = $0 { true } else { false } }
        #expect(bends.count == 4, "one line for each bend")
        #expect(sheet.dxf().contains("BEND"))
        await engine.stop()
    }

    @Test func aTabIsAStripAsWideAsItsLineAndNoWider() async throws {
        let engine = CADEngine()
        let tab = CADFeature.flange("bent", base: "sheet", from: [20, 0, 0], to: [60, 0, 0], toward: "top", height: 20, radius: 2)
        let pattern = try await engine.flatPattern(CADRecipe(features: [sheet, tab]))
        let strip = allowance() + 20
        #expect(sameArea(pattern.outline, 6000 + 40 * strip) && abs(pattern.size.x - 100) < 1e-6, "\(area(pattern.outline))")
        #expect(near(pattern.bends[0].from, [20, -allowance() / 2]) && near(pattern.bends[0].to, [60, -allowance() / 2]))
        await engine.stop()
    }

    @Test func aPartThatDoesNotEndInFlangesIsRefusedWithTheStepThatEndsIt() async throws {
        let engine = CADEngine()
        let bare = try await refused(CADRecipe(features: [sheet]), engine)
        #expect(bare.contains("sheet") && bare.contains("is a box, not a flange"), "\(bare)")
        let drilled = CADRecipe(features: [sheet, front(), .hole("drilled", base: "bent", at: [50, 30, 2], axis: "z", radius: 3, distance: -2)])
        let after = try await refused(drilled, engine)
        #expect(after.contains("drilled") && after.contains("is a hole, not a flange"), "\(after)")
        await engine.stop()
    }

    @Test func aFlangeThatRisesAlongAnotherAxisThanTheFirstIsRefusedWithBothNames() async throws {
        let engine = CADEngine()
        // A hem folded back from the top of the wall rises along y, not along z like the wall itself.
        let hem = CADFeature.flange("hem", base: "bent", from: [0, -3, 24], to: [100, -3, 24], toward: "back", height: 10, radius: 2)
        let message = try await refused(CADRecipe(features: [sheet, front(), hem]), engine)
        #expect(message.contains("hem") && message.contains("back") && message.contains("bent") && message.contains("top"), "\(message)")
        await engine.stop()
    }

    @Test func aSheetThatIsNotOneThicknessIsRefused() async throws {
        let engine = CADEngine()
        let recipe = CADRecipe(features: [
            sheet, .cylinder("boss", radius: 5, height: 5, at: [50, 30, 2]), .union("plate", base: "sheet", tool: "boss"),
            .flange("bent", base: "plate", from: [0, 0, 0], to: [100, 0, 0], toward: "top", height: 20, radius: 2),
        ])
        let message = try await refused(recipe, engine)
        #expect(message.contains("not a plate of one thickness"), "\(message)")
        await engine.stop()
    }

    @Test func aKOutsideZeroToOneIsRefusedWithItsNumber() async throws {
        let engine = CADEngine()
        for k in [-0.1, 1.5] {
            let message = try await refused(CADRecipe(features: [sheet, front()]), engine, k: k)
            #expect(message.contains("k must be between 0 and 1"), "\(k): \(message)")
        }
        await engine.stop()
    }

    @Test func aFlangeThatCannotBeBuiltIsNamedAsAnyFeatureIs() async throws {
        let engine = CADEngine()
        do {
            _ = try await engine.flatPattern(CADRecipe(features: [sheet, front(height: 0)]))
            Issue.record("the pattern was made")
        } catch let CADError.feature(_, name, message) {
            #expect(name == "bent" && message.contains("height must be more than 0"), "\(message)")
        }
        await engine.stop()
    }
}
