import CrucibleCAD
import CrucibleGeometry
import Testing

@testable import CrucibleUI

/// What each button of the step menu adds to a block 40 × 20 × 10 mm standing at the origin, in millimetres.
@Suite struct FeatureAdditionTests {
    private let block = CADPartRecipe(features: [.box("body", size: [40, 20, 10]), .cylinder("bore", radius: 3.2, height: 10, at: [20, 10, 0]), .cut("block", base: "body", tool: "bore")])
    private let bounds = AABB(min: [0, 0, 0], max: [0.04, 0.02, 0.01])

    private func features(_ addition: FeatureAddition, for recipe: CADPartRecipe? = nil) -> [CADFeature] {
        addition.features(for: recipe ?? block, in: bounds)
    }

    @Test func aBoxOrACylinderStandsOnTheTopAtTheMiddleAndJoinsTheResult() {
        #expect(features(.box) == [.box("box1", size: [10, 10, 10], at: [15, 5, 10]), .union("union1", base: "block", tool: "box1")])
        #expect(features(.cylinder) == [.cylinder("cylinder1", radius: 5, height: 10, at: [20, 10, 10]), .union("union1", base: "block", tool: "cylinder1")])
    }

    @Test func aBallIsHalfSunkInTheTopAndAGearStandsOnItAtTheMiddle() {
        #expect(features(.sphere) == [.sphere("sphere1", radius: 5, at: [20, 10, 10]), .union("union1", base: "block", tool: "sphere1")])
        #expect(features(.gear) == [
            .gear("gear1", module: 0.7, teeth: 12, height: 5, at: [20, 10, 10]), .union("union1", base: "block", tool: "gear1"),
        ])
    }

    @Test func aGearOfASmallPartKeepsTheSmallestModuleThatIsBuilt() {
        // Half the wide side is 3 mm, and 12 teeth of a module of a fourteenth of it would be 0.2: the least is 0.5.
        let small = AABB(min: [0, 0, 0], max: [0.006, 0.006, 0.004])
        #expect(FeatureAddition.gear.features(for: block, in: small) == [
            .gear("gear1", module: 0.5, teeth: 12, height: 1.5, at: [3, 3, 4]), .union("union1", base: "block", tool: "gear1"),
        ])
    }

    @Test func aWordStandsRaisedInTheMiddleOfTheTopInCapitalsOfAtMostFiveMillimetres() {
        #expect(features(.text) == [
            .text("text1", "Текст", capHeight: 5, height: 1, at: [20, 10, 10], centered: true), .union("union1", base: "block", tool: "text1"),
        ])
    }

    @Test func theWordOfASmallPartIsAsSmallAsItsNarrowerSideAndItsThicknessAsTheOtherStepsUse() {
        // A quarter of the 4 mm side, and a tenth of the 2 mm height.
        let small = AABB(min: [0, 0, 0], max: [0.006, 0.004, 0.002])
        #expect(FeatureAddition.text.features(for: block, in: small).first == .text("text1", "Текст", capHeight: 1, height: 0.2, at: [3, 2, 2], centered: true))
    }

    @Test func extrudingAddsAPatchOnTheTopAndCuttingMakesAPocketFromIt() {
        let patch = CADSketch.rectangle(width: 10, height: 10, at: [15, 5], plane: .xy, offset: 10)
        #expect(features(.extrude) == [.pad("pad1", sketch: patch, distance: 5, base: "block")])
        // Half a patch deep, from a plane below the top to one millimetre above it, so that the cut opens through the top.
        let pocket = CADSketch.rectangle(width: 10, height: 10, at: [15, 5], plane: .xy, offset: 5)
        #expect(features(.cut) == [.pocket("pocket1", sketch: pocket, distance: 6, base: "block")])
    }

    @Test func aHoleGoesThroughAtTheMiddle() {
        #expect(features(.hole) == [.cylinder("hole1", radius: 3, height: 12, at: [20, 10, -1]), .cut("drill1", base: "block", tool: "hole1")])
    }

    @Test func aRowOfHolesRunsAlongTheLongerSideAQuarterOfItApart() {
        #expect(features(.holeRow) == [
            .cylinder("hole1", radius: 2, height: 12, at: [10, 10, -1]),
            .linearArray("row1", base: "hole1", count: 3, step: [10, 0, 0]),
            .cut("drill1", base: "block", tool: "row1"),
        ])
        let upright = AABB(min: [0, 0, 0], max: [0.02, 0.04, 0.01])
        #expect(FeatureAddition.holeRow.features(for: block, in: upright) == [
            .cylinder("hole1", radius: 2, height: 12, at: [10, 10, -1]),
            .linearArray("row1", base: "hole1", count: 3, step: [0, 10, 0]),
            .cut("drill1", base: "block", tool: "row1"),
        ])
    }

    @Test func sixHolesStandOnACircleAboutTheMiddle() {
        #expect(features(.holeCircle) == [
            .cylinder("hole1", radius: 1, height: 12, at: [26, 10, -1]),
            .circularArray("ring1", base: "hole1", count: 6, axis: "z", at: [20, 10, 0]),
            .cut("drill1", base: "block", tool: "ring1"),
        ])
    }

    @Test func theNamesOfArraysAreNeverTakenEither() {
        var taken = block
        taken.features += [
            .cylinder("hole1", radius: 1, height: 1), .linearArray("row1", base: "hole1", count: 2, step: [1, 0, 0]),
            .cut("drill1", base: "block", tool: "row1"),
        ]
        #expect(features(.holeRow, for: taken).map(\.id) == ["hole2", "row2", "drill2"])
        #expect(features(.holeCircle, for: taken).map(\.id) == ["hole2", "ring1", "drill2"])
    }

    @Test func edgesAreRoundedOrBeveledByAtMostATenthOfTheThinnestSide() {
        #expect(features(.fillet) == [.fillet("fillet1", base: "block", radius: 1)])
        #expect(features(.chamfer) == [CADFeature(kind: .chamfer, id: "chamfer1", base: "block", distance: 1, edges: "all")])
        let thin = AABB(min: [0, 0, 0], max: [0.04, 0.02, 0.004])
        #expect(FeatureAddition.fillet.features(for: block, in: thin) == [.fillet("fillet1", base: "block", radius: 0.4)])
    }

    @Test func aShellHasAWallOfATenthOfTheThinnestSideAndTheTopOpen() {
        #expect(features(.shell) == [.shell("shell1", base: "block", distance: 1, faces: ["top"])])
        let thick = AABB(min: [0, 0, 0], max: [0.4, 0.4, 0.4])
        #expect(FeatureAddition.shell.features(for: block, in: thick) == [.shell("shell1", base: "block", distance: 2, faces: ["top"])], "at most 2 mm")
    }

    @Test func aMirrorStandsAtTheRightEndOfThePart() {
        #expect(features(.mirror) == [.mirror("mirror1", base: "block", axis: "x", at: [40, 0, 0])])
    }

    @Test func smallPartsGetSmallFeaturesAndNamesAreNeverTaken() {
        let small = AABB(min: [0, 0, 0], max: [0.006, 0.004, 0.002])
        #expect(FeatureAddition.box.features(for: block, in: small).first == .box("box1", size: [3, 3, 3], at: [1.5, 0.5, 2]))
        var taken = block
        taken.features += [.box("box1", size: [1, 1, 1]), .union("union1", base: "block", tool: "box1")]
        #expect(features(.box, for: taken).map(\.id) == ["box2", "union2"])
        #expect(features(.hole, for: taken).map(\.id) == ["hole1", "drill1"])
    }

    @Test func theResultTheStepsBuildOnIsTheNamedOneElseTheLast() {
        var named = block
        named.result = "bore"
        #expect(features(.fillet, for: named).first?.base == "bore")
        #expect(features(.fillet).first?.base == "block")
    }
}
