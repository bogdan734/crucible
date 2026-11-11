import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A step that leaves nothing is refused by name and with the reason. FreeCAD answers it with an empty compound that is valid and has
/// no box to measure, and what came back from the engine was "RuntimeError: Bnd_Box is void", which says nothing of the step.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADEmptyStepTests {
    @Test func aCommonOfSolidsThatDoNotMeetIsRefusedAtItsStepAsSharingNothing() async throws {
        let engine = CADEngine()
        do {
            _ = try await engine.run(
                CADRecipe(features: [
                    .box("a", size: [10, 10, 10]), .box("b", size: [10, 10, 10], at: [50, 0, 0]), CADFeature(kind: .common, id: "shared", base: "a", tool: "b"),
                ]))
            Issue.record("two boxes 40 mm apart share nothing")
        } catch let CADError.feature(index, name, message) {
            #expect(index == 2 && name == "shared" && message.contains("do not overlap"), "\(message)")
        }
        await engine.stop()
    }

    @Test func aCutThatCoversTheWholeBaseIsRefusedAtItsStep() async throws {
        let engine = CADEngine()
        do {
            _ = try await engine.run(
                CADRecipe(features: [
                    .box("a", size: [10, 10, 10]), .box("b", size: [30, 30, 30], at: [-10, -10, -10]), .cut("gone", base: "a", tool: "b"),
                ]))
            Issue.record("a block that holds the whole of another leaves nothing of it")
        } catch let CADError.feature(index, name, message) {
            #expect(index == 2 && name == "gone" && message.contains("nothing is left"), "\(message)")
        }
        await engine.stop()
    }

    @Test func aCommonThatSharesPartOfThemIsKept() async throws {
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .box("a", size: [10, 10, 10]), .box("b", size: [10, 10, 10], at: [5, 0, 0]), CADFeature(kind: .common, id: "shared", base: "a", tool: "b"),
            ]))
        #expect(abs(result.volume * 1e9 - 500) < 1e-6, "the half that both hold: \(result.volume * 1e9) mm3")
        await engine.stop()
    }
}
