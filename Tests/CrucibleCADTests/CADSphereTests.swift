import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// Round bodies built with FreeCAD and measured against their closed formulas: the ball is a primitive, its centre at `at`; the
/// ring and the dome are made from steps that were there before, and the tests keep them that way.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADSphereTests {
    private func cubicMillimetres(_ result: CADResult) -> Double { result.volume * 1e9 }

    private func millimetres(_ point: SIMD3<Double>) -> SIMD3<Double> { point * 1000 }

    @Test func aBallHasTheVolumeOfASphereAndItsCentreWhereItIsPut() async throws {
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.sphere("ball", radius: 10, at: [5, 6, 7])]))
        let expected = 4.0 / 3 * Double.pi * 1000
        #expect(abs(cubicMillimetres(result) / expected - 1) < 1e-6, "\(cubicMillimetres(result)) mm3, expected \(expected)")
        #expect(result.solids == 1 && result.faces == 1, "\(result.solids) solids, \(result.faces) faces")
        let low = millimetres(result.bounds.min), high = millimetres(result.bounds.max)
        #expect(abs(low.x + 5) < 1e-6 && abs(low.y + 4) < 1e-6 && abs(low.z + 3) < 1e-6, "\(low)")
        #expect(abs(high.x - 15) < 1e-6 && abs(high.y - 16) < 1e-6 && abs(high.z - 17) < 1e-6, "\(high)")
        await engine.stop()
    }

    @Test func aBallDrilledThroughIsANapkinRingWhoseVolumeDependsOnlyOnItsHeight() async throws {
        // What is left of a ball of radius R drilled through its middle by a hole of radius r is a ring of height h = 2 sqrt(R² - r²),
        // whatever R is: pi h³ / 6.
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .sphere("ball", radius: 10),
                .cylinder("bore", radius: 3, height: 24, at: [0, 0, -12]),
                .cut("ring", base: "ball", tool: "bore"),
            ]))
        let height = 2 * (100.0 - 9).squareRoot()
        let expected = Double.pi * height * height * height / 6
        #expect(abs(cubicMillimetres(result) - expected) < 1e-3, "\(cubicMillimetres(result)) mm3, expected \(expected)")
        #expect(result.solids == 1)
        await engine.stop()
    }

    @Test func aDomeIsABallCutByABoxAndHasHalfItsVolume() async throws {
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .sphere("ball", radius: 10),
                .box("above", size: [30, 30, 15], at: [-15, -15, 0]),
                CADFeature(kind: .common, id: "dome", base: "ball", tool: "above"),
            ]))
        #expect(abs(cubicMillimetres(result) - 2.0 / 3 * Double.pi * 1000) < 1e-3, "\(cubicMillimetres(result)) mm3")
        let size = millimetres(result.bounds.max - result.bounds.min)
        #expect(abs(size.x - 20) < 1e-6 && abs(size.y - 20) < 1e-6 && abs(size.z - 10) < 1e-6, "\(size)")
        await engine.stop()
    }

    @Test func aBallOnAPostIsOneSolidWhoseVolumeIsTheBallAndTheRestOfThePost() async throws {
        // A knob: the post of radius 3 and height 12 ends in a ball of radius 8 whose centre is at the top of the post.
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .cylinder("post", radius: 3, height: 12),
                .sphere("ball", radius: 8, at: [0, 0, 12]),
                .union("knob", base: "post", tool: "ball"),
            ]))
        // The ball swallows the top of the post: at distance ρ from the axis it covers sqrt(64 - ρ²) of it, so what it swallows is
        // the integral of 2 pi ρ sqrt(64 - ρ²) from 0 to 3, which is 2 pi / 3 (512 - 55 sqrt(55)).
        let swallowed = 2 * Double.pi / 3 * (512 - 55 * 55.0.squareRoot())
        let expected = Double.pi * 9 * 12 - swallowed + 4.0 / 3 * Double.pi * 512
        #expect(abs(cubicMillimetres(result) - expected) < 1e-3, "\(cubicMillimetres(result)) mm3, expected \(expected)")
        #expect(result.solids == 1)
        let size = millimetres(result.bounds.max - result.bounds.min)
        #expect(abs(size.z - 20) < 1e-6 && abs(size.x - 16) < 1e-6, "\(size)")
        await engine.stop()
    }

    @Test func aRingIsACircleTurnedAboutAnAxisThatIsOffItsCentre() async throws {
        // A torus: a circle of radius 3 whose centre is 20 mm from the axis it turns about, 2 pi² R r².
        let engine = CADEngine()
        let tube = CADSketch.circle(radius: 3, at: [20, 0])
        let result = try await engine.run(
            CADRecipe(features: [CADFeature(kind: .revolve, id: "ring", sketch: tube, angle: 360, axis: "y")]))
        let expected = 2 * Double.pi * Double.pi * 20 * 9
        #expect(abs(cubicMillimetres(result) - expected) < 1e-3, "\(cubicMillimetres(result)) mm3, expected \(expected)")
        let size = millimetres(result.bounds.max - result.bounds.min)
        #expect(abs(size.x - 46) < 1e-6 && abs(size.z - 46) < 1e-6 && abs(size.y - 6) < 1e-6, "\(size)")
        await engine.stop()
    }
}
