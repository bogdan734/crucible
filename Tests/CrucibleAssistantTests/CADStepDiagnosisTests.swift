import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant
@testable import CrucibleCAD

/// What the answer says of a step that changed nothing and of a result in pieces, and the rows that list the steps;
/// none of it needs FreeCAD.
@MainActor @Suite struct CADStepDiagnosisTests {
    private func result(_ steps: [CADResult.Step], solids: Int = 1) -> CADResult {
        CADResult(
            step: URL(fileURLWithPath: "/tmp/a.step"), stl: URL(fileURLWithPath: "/tmp/a.stl"), volume: steps.last?.volume ?? 0,
            bounds: AABB(min: [0, 0, 0], max: [0.1, 0.1, 0.1]), valid: true, faces: 6, edges: 12, triangles: 12, looseSketches: [],
            steps: steps, solids: solids)
    }

    private func step(_ id: String, _ kind: String, _ volume: Double, base: String? = nil, from baseVolume: Double? = nil) -> CADResult.Step {
        CADResult.Step(id: id, kind: kind, volume: volume, size: [0.1, 0.1, 0.1], base: base, baseVolume: baseVolume)
    }

    @Test func aCutThatRemovedNothingIsNamedWithItsBase() {
        let found = ToolBox.stepDiagnoses(
            result([step("plate", "box", 8e-6), step("bore", "cylinder", 5e-7), step("part", "cut", 8e-6, base: "plate", from: 8e-6)]))
        #expect(found.count == 1 && found[0].hasPrefix("noEffect:"), "\(found)")
        #expect(found[0].contains("'part' (cut)") && found[0].contains("removed nothing from 'plate'") && found[0].contains("does not touch"), "\(found)")
    }

    @Test func aPocketThatRemovedNothingSaysWhichWayToTry() {
        let found = ToolBox.stepDiagnoses(result([step("base", "pad", 2e-5), step("hole", "pocket", 2e-5, base: "base", from: 2e-5)]))
        #expect(found.count == 1 && found[0].contains("'hole' (pocket) removed nothing from 'base'"), "\(found)")
        #expect(found[0].contains("other sign of its distance"), "\(found)")
    }

    @Test func aUnionOrPadThatAddedNothingAndARoundThatChangedNothingAreNamed() {
        let found = ToolBox.stepDiagnoses(
            result([
                step("a", "box", 1e-6), step("b", "union", 1e-6, base: "a", from: 1e-6), step("c", "pad", 1e-6, base: "b", from: 1e-6),
                step("d", "fillet", 1e-6, base: "c", from: 1e-6), step("e", "chamfer", 1e-6, base: "d", from: 1e-6),
            ]))
        #expect(found.count == 4, "\(found)")
        #expect(found[0].contains("'b' (union) added nothing to 'a'") && found[1].contains("'c' (pad) added nothing to 'b'"), "\(found)")
        #expect(found[2].contains("'d' (fillet) changed nothing on 'c'") && found[3].contains("'e' (chamfer) changed nothing on 'd'"), "\(found)")
    }

    @Test func aHoleThatRemovedNothingSaysWhatToCheck() {
        let found = ToolBox.stepDiagnoses(result([step("plate", "box", 1.6e-5), step("drill", "hole", 1.6e-5, base: "plate", from: 1.6e-5)]))
        #expect(found.count == 1 && found[0].contains("'drill' (hole) removed nothing from 'plate'"), "\(found)")
        #expect(found[0].contains("at, axis and the sign of distance"), "\(found)")
    }

    @Test func aMirrorThatAddedNothingSaysTheSolidIsSymmetricAlreadyOrThePlaneIsWrong() {
        let found = ToolBox.stepDiagnoses(result([step("half", "box", 6e-6), step("whole", "mirror", 6e-6, base: "half", from: 6e-6)]))
        #expect(found.count == 1 && found[0].contains("'whole' (mirror) added nothing to 'half'"), "\(found)")
        #expect(found[0].contains("symmetric about that plane already") && found[0].contains("axis, at"), "\(found)")
    }

    @Test func stepsThatChangedTheVolumeAndKindsWithNoBaseToJudgeAreLeftAlone() {
        let found = ToolBox.stepDiagnoses(
            result([
                step("plate", "box", 8e-6), step("part", "cut", 7e-6, base: "plate", from: 8e-6),
                step("row", "linear_array", 2.1e-5, base: "part", from: 7e-6), step("same", "common", 7e-6, base: "row", from: 7e-6),
                step("lone", "circular_array", 7e-6, base: "same", from: 7e-6),
            ]))
        #expect(found.isEmpty, "an array is meant to repeat and a common may keep all of its base: \(found)")
    }

    @Test func aResultInPiecesIsNamedWithTheirNumber() {
        let found = ToolBox.stepDiagnoses(result([step("one", "box", 1e-6)], solids: 3))
        #expect(found.count == 1 && found[0].hasPrefix("separateSolids:") && found[0].contains("3 solids"), "\(found)")
    }

    @Test func theRowsListEachStepInMetresAndCubicMetresUpToAFewDozen() throws {
        let steps = [step("plate", "box", 8e-6), step("part", "cut", 7e-6, base: "plate", from: 8e-6)]
        let rows = try #require(ToolBox.stepRows(result(steps)))
        #expect(rows.count == 2 && rows[0]["id"] == "plate" && rows[0]["kind"] == "box" && rows[1]["id"] == "part", "\(rows)")
        #expect(rows[0]["volume"]?.number == 8e-6 && rows[0]["size"] == [0.1, 0.1, 0.1] && rows[1]["volume"]?.number == 7e-6, "\(rows)")
        let many = (0..<31).map { step("s\($0)", "box", 1e-6) }
        #expect(ToolBox.stepRows(result(many)) == nil, "a long build lists only what is wrong, to keep the answer short")
    }
}
