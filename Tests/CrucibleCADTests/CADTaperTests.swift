import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// A pad or a pocket whose walls lean, built with FreeCAD and measured against the volume of the frustum it makes: the far end of
/// the outline is the near end moved in by distance × tan(taper) on each side.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADTaperTests {
    private func cubicMillimetres(_ result: CADResult) -> Double { result.volume * 1e9 }

    /// A square frustum of height h with sides a at the near end and b at the far end.
    private func squareFrustum(_ a: Double, _ b: Double, height h: Double) -> Double { h / 3 * (a * a + b * b + a * b) }

    private func coneFrustum(_ r: Double, _ s: Double, height h: Double) -> Double { Double.pi * h / 3 * (r * r + r * s + s * s) }

    private func lean(_ degrees: Double, over height: Double) -> Double { height * tan(degrees * Double.pi / 180) }

    private func pad(taper: CADValue?, distance: CADValue = 10, sketch: CADSketch = .rectangle(width: 20, height: 20)) -> CADRecipe {
        CADRecipe(features: [.pad("post", sketch: sketch, distance: distance, taper: taper)])
    }

    private func refused(_ recipe: CADRecipe, _ engine: CADEngine) async throws -> String {
        do {
            _ = try await engine.run(recipe)
        } catch let CADError.feature(_, _, message) {
            return message
        }
        Issue.record("the taper was built")
        return ""
    }

    @Test func aSquareTaperedInwardMakesAFrustumWhoseBoxIsTheNearEnd() async throws {
        let engine = CADEngine()
        let result = try await engine.run(pad(taper: 10))
        let top = 20 - 2 * lean(10, over: 10)
        #expect(abs(cubicMillimetres(result) - squareFrustum(20, top, height: 10)) < 1e-3, "\(cubicMillimetres(result)) mm3")
        #expect(result.solids == 1 && result.faces == 6)
        let size = (result.bounds.max - result.bounds.min) * 1000
        #expect(abs(size.x - 20) < 1e-6 && abs(size.y - 20) < 1e-6 && abs(size.z - 10) < 1e-6, "\(size)")
        await engine.stop()
    }

    @Test func aCircleTaperedInwardMakesACone() async throws {
        let engine = CADEngine()
        let result = try await engine.run(pad(taper: 5, distance: 20, sketch: .circle(radius: 10)))
        let top = 10 - lean(5, over: 20)
        #expect(abs(cubicMillimetres(result) - coneFrustum(10, top, height: 20)) < 1e-3, "\(cubicMillimetres(result)) mm3")
        #expect(result.faces == 3)
        await engine.stop()
    }

    @Test func aNegativeTaperFlaresTheWallsAndTheBoxFollowsTheFarEnd() async throws {
        let engine = CADEngine()
        let result = try await engine.run(pad(taper: -10))
        let top = 20 + 2 * lean(10, over: 10)
        #expect(abs(cubicMillimetres(result) - squareFrustum(20, top, height: 10)) < 1e-3, "\(cubicMillimetres(result)) mm3")
        let size = (result.bounds.max - result.bounds.min) * 1000
        #expect(abs(size.x - top) < 1e-6 && abs(size.y - top) < 1e-6, "\(size)")
        await engine.stop()
    }

    @Test func noTaperOrAnAngleOfZeroIsTheStraightPad() async throws {
        let engine = CADEngine()
        for taper: CADValue? in [nil, 0] {
            let result = try await engine.run(pad(taper: taper))
            #expect(abs(cubicMillimetres(result) - 4000) < 1e-6, "\(String(describing: taper)): \(cubicMillimetres(result)) mm3")
        }
        await engine.stop()
    }

    @Test func aPushedTheOtherWayLeansTheSameWayFromTheNearEnd() async throws {
        let engine = CADEngine()
        // A negative distance goes down from the plane; the walls still narrow along the push.
        let result = try await engine.run(pad(taper: 10, distance: -10))
        let top = 20 - 2 * lean(10, over: 10)
        #expect(abs(cubicMillimetres(result) - squareFrustum(20, top, height: 10)) < 1e-3, "\(cubicMillimetres(result)) mm3")
        #expect(abs(result.bounds.min.z + 0.01) < 1e-9 && abs(result.bounds.max.z) < 1e-9, "\(result.bounds)")
        await engine.stop()
    }

    @Test func aTaperedPadJoinsItsBase() async throws {
        let engine = CADEngine()
        let boss = CADSketch.rectangle(width: 20, height: 20, at: [10, 10], plane: .xy, offset: 5)
        let recipe = CADRecipe(features: [.box("plate", size: [40, 40, 5]), .pad("boss", sketch: boss, distance: 10, base: "plate", taper: 10)])
        let result = try await engine.run(recipe)
        let top = 20 - 2 * lean(10, over: 10)
        #expect(abs(cubicMillimetres(result) - (8000 + squareFrustum(20, top, height: 10))) < 1e-3 && result.solids == 1, "\(cubicMillimetres(result)) mm3")
        await engine.stop()
    }

    @Test func aTaperedPocketCutsTheFrustumAndTheHoleNarrowsAlongTheCut() async throws {
        let engine = CADEngine()
        let dimple = CADSketch.circle(radius: 15, at: [30, 30], plane: .xy, offset: 20)
        let recipe = CADRecipe(features: [.box("plate", size: [60, 60, 20]), .pocket("dimple", sketch: dimple, distance: -15, base: "plate", taper: 10)])
        let result = try await engine.run(recipe)
        let bottom = 15 - lean(10, over: 15)
        #expect(abs(cubicMillimetres(result) - (72000 - coneFrustum(15, bottom, height: 15))) < 1e-3, "\(cubicMillimetres(result)) mm3")
        await engine.stop()
    }

    @Test func theTaperMayBeAFormula() async throws {
        let engine = CADEngine()
        var recipe = pad(taper: "a * 2")
        recipe.parameters = ["a": 5]
        let result = try await engine.run(recipe)
        let top = 20 - 2 * lean(10, over: 10)
        #expect(abs(cubicMillimetres(result) - squareFrustum(20, top, height: 10)) < 1e-3, "\(cubicMillimetres(result)) mm3")
        await engine.stop()
    }

    @Test func aTaperThatLeavesNothingOfTheOutlineIsRefusedWithTheNumbers() async throws {
        let engine = CADEngine()
        let message = try await refused(pad(taper: 10, distance: 100), engine)
        #expect(message.contains("10 degrees") && message.contains("100 mm") && message.contains("more than the outline has"), "\(message)")
        let flat = try await refused(pad(taper: 95), engine)
        #expect(flat.contains("between -90 and 90"), "\(flat)")
        await engine.stop()
    }

    @Test func aTaperNeedsOneOutlineWithoutHoles() async throws {
        let engine = CADEngine()
        let ring = CADSketch(elements: [.circle(center: [0, 0], radius: 10), .circle(center: [0, 0], radius: 5)])
        let message = try await refused(pad(taper: 5, sketch: ring), engine)
        #expect(message.contains("one closed outline") && message.contains("2 outlines"), "\(message)")
        await engine.stop()
    }
}
