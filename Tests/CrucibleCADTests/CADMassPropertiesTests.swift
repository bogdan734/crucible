import Foundation
import Testing

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// The principal moments of an inertia tensor, read back from numbers made by turning known ones.
struct CADInertiaMathTests {
    @Test func theMomentsOfADiagonalTensorAreItsDiagonalSmallestFirst() {
        let moments = CADMassProperties(centerOfMass: .zero, diagonal: [3, 1, 2]).principalMoments
        #expect(moments == [1, 2, 3])
    }

    @Test func aTensorTurnedFromItsPrincipalAxesGivesTheMomentsItWasTurnedFrom() {
        // 650000, 500000 and 250000 turned 45 degrees about z: the products of inertia are what the turn makes of the difference.
        let moments = CADMassProperties(centerOfMass: .zero, diagonal: [575_000, 575_000, 250_000], products: [75_000, 0, 0]).principalMoments
        #expect(abs(moments.x - 250_000) < 1e-6 && abs(moments.y - 500_000) < 1e-6 && abs(moments.z - 650_000) < 1e-6, "\(moments)")
    }

    @Test func aTensorTurnedThirtyDegreesAboutZIsReadBackAsTheNumbersItWasTurnedFrom() {
        // R diag(7, 2, 3) Rᵀ for R the turn by 30 degrees about z: c = cos 30°, s = sin 30°.
        let c = 3.0.squareRoot() / 2, s = 0.5
        let xx = 7 * c * c + 2 * s * s, yy = 7 * s * s + 2 * c * c, xy = (7 - 2) * c * s
        let moments = CADMassProperties(centerOfMass: .zero, diagonal: [xx, yy, 3], products: [xy, 0, 0]).principalMoments
        #expect(abs(moments.x - 2) < 1e-12 && abs(moments.y - 3) < 1e-12 && abs(moments.z - 7) < 1e-12, "\(moments)")
    }
}

/// Where the mass of a solid is and how it resists turning, for a density of 1, against the closed formulas of boxes, cylinders and
/// balls. Millimetres and mm⁵ in the tests; the result keeps metres.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADMassPropertiesTests {
    private func millimetres(_ point: SIMD3<Double>) -> SIMD3<Double> { point * 1000 }

    /// The moments in mm⁵, smallest first.
    private func moments(_ result: CADResult) -> [Double] {
        let found = result.massProperties.principalMoments * 1e15
        return [found.x, found.y, found.z]
    }

    private func expect(_ found: [Double], _ wanted: [Double], _ note: String) {
        #expect(found.count == wanted.count && zip(found, wanted).allSatisfy { abs($0 - $1) <= 1e-9 * Swift.max(1, abs($1)) }, "\(note): \(found), wanted \(wanted)")
    }

    @Test func aBoxHasItsCentreAtTheMiddleAndTheMomentsOfASlab() async throws {
        // 10 × 20 × 30 mm = 6000 mm³ standing at x = 100: V/12 (b² + c²) for each axis, about the centre, wherever the box stands.
        let engine = CADEngine()
        let result = try await engine.run(CADRecipe(features: [.box("b", size: [10, 20, 30], at: [100, 0, 0])]))
        let centre = millimetres(result.massProperties.centerOfMass)
        #expect(abs(centre.x - 105) < 1e-9 && abs(centre.y - 10) < 1e-9 && abs(centre.z - 15) < 1e-9, "\(centre)")
        expect(moments(result), [250_000, 500_000, 650_000], "box")
        await engine.stop()
    }

    @Test func aCylinderAndABallHaveTheMomentsOfTheirFormulas() async throws {
        let engine = CADEngine()
        // Radius 5, height 20: about its axis V r²/2, across it V (3 r² + h²) / 12.
        let cylinder = try await engine.run(CADRecipe(features: [.cylinder("c", radius: 5, height: 20)]))
        let volume = Double.pi * 25 * 20
        expect(moments(cylinder), [volume * 25 / 2, volume * (75 + 400) / 12, volume * (75 + 400) / 12], "cylinder")
        let cylinderCentre = millimetres(cylinder.massProperties.centerOfMass)
        #expect(abs(cylinderCentre.x) < 1e-9 && abs(cylinderCentre.y) < 1e-9 && abs(cylinderCentre.z - 10) < 1e-9, "\(cylinderCentre)")
        // A ball of radius 10: 2/5 V r² about every axis, its centre where it was put.
        let ball = try await engine.run(CADRecipe(features: [.sphere("s", radius: 10, at: [5, 6, 7])]))
        let each = 4.0 / 3 * Double.pi * 1000 * 0.4 * 100
        expect(moments(ball), [each, each, each], "ball")
        let ballCentre = millimetres(ball.massProperties.centerOfMass)
        #expect(abs(ballCentre.x - 5) < 1e-9 && abs(ballCentre.y - 6) < 1e-9 && abs(ballCentre.z - 7) < 1e-9, "\(ballCentre)")
        await engine.stop()
    }

    @Test func aHoleMovesTheCentreAwayFromItAndTakesItsOwnMomentsOut() async throws {
        // A bar 40 × 10 × 10 with a through hole of radius 3 along z at x = 30 (the right quarter): the hole's mass, V_h = 90π mm³ of the 4000,
        // is taken out, so the centre moves left by V_h (30 - 20) / (4000 - V_h).
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .box("bar", size: [40, 10, 10]),
                .cylinder("hole", radius: 3, height: 12, at: [30, 5, -1]),
                .cut("part", base: "bar", tool: "hole"),
            ]))
        let hole = Double.pi * 9 * 10
        let centre = millimetres(result.massProperties.centerOfMass)
        #expect(abs(centre.x - (20 - hole * 10 / (4000 - hole))) < 1e-9 && abs(centre.y - 5) < 1e-9 && abs(centre.z - 5) < 1e-9, "\(centre)")
        // About z through that centre: the bar's V (a² + b²) / 12 about its own, less the hole's own V r²/2 and the shift of both.
        let shift = hole * 10 / (4000 - hole)
        let bar = 4000.0 / 12 * (1600 + 100) + 4000 * shift * shift
        let drilled = bar - (hole * 9 / 2 + hole * (10 + shift) * (10 + shift))
        let found = result.massProperties.diagonal.z * 1e15
        #expect(abs(found - drilled) < 1e-6 * drilled, "\(found), wanted \(drilled)")
        await engine.stop()
    }

    @Test func aTurnedBoxHasItsTensorInTheGlobalAxes() async throws {
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .box("b", size: [10, 20, 30]),
                .rotate("turned", base: "b", axis: "z", angle: 45, at: [5, 10, 15]),
            ]))
        // The 10 mm side lies along the diagonal now: 575000 on x and y, and the products of inertia are +75000.
        let (diagonal, products) = (result.massProperties.diagonal * 1e15, result.massProperties.products * 1e15)
        expect([diagonal.x, diagonal.y, diagonal.z, products.x, products.y, products.z], [575_000, 575_000, 250_000, 75_000, 0, 0], "tensor")
        expect(moments(result), [250_000, 500_000, 650_000], "moments")
        await engine.stop()
    }

    @Test func solidsOfDifferentSizesWeighTheCentreByTheirVolume() async throws {
        // A cube of 10 mm and a post of 10 × 10 × 30 mm 30 mm beside it: 1000 and 3000 mm³, centres (5, 5, 5) and (35, 5, 15), so the
        // middle is at (27.5, 5, 12.5). y is a principal axis (no centre is off y = 5), and about it the two add their own
        // V (a² + c²) / 12 and V (dx² + dz²) for d = (-22.5, 0, -7.5) and (7.5, 0, 2.5): 1016666.67 mm⁵.
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [.box("cube", size: [10, 10, 10]), .box("post", size: [10, 10, 30], at: [30, 0, 0]), .union("both", base: "cube", tool: "post")]))
        #expect(result.solids == 2)
        let centre = millimetres(result.massProperties.centerOfMass)
        #expect(abs(centre.x - 27.5) < 1e-9 && abs(centre.y - 5) < 1e-9 && abs(centre.z - 12.5) < 1e-9, "\(centre)")
        let aboutY = result.massProperties.diagonal.y * 1e15
        #expect(abs(aboutY - 1_016_666.6666666667) < 1e-6, "\(aboutY)")
        await engine.stop()
    }

    @Test func solidsApartAreOneBodyAndTheirTensorsAreAddedByTheParallelAxisRule() async throws {
        // Two turned boxes, centres at (20, 20, 15) and (-20, -20, 15): about the middle of the pair, each adds its own tensor and V (|d|² E - d dᵀ)
        // for d = (±20, ±20, 0): xx = yy = 2 (575000 + 6000 · 400), zz = 2 (250000 + 6000 · 800), xy = 2 · 75000 - 2 · 6000 · 400.
        // The products matter: with the sign of the shift the other way round the moments would be 1.0e6 and 10.9e6 and not 1.3e6 and 10.6e6.
        let engine = CADEngine()
        let result = try await engine.run(
            CADRecipe(features: [
                .box("a0", size: [10, 20, 30], at: [15, 10, 0]),
                .rotate("a", base: "a0", axis: "z", angle: 45, at: [20, 20, 15]),
                .box("b0", size: [10, 20, 30], at: [-25, -30, 0]),
                .rotate("b", base: "b0", axis: "z", angle: 45, at: [-20, -20, 15]),
                .union("both", base: "a", tool: "b"),
            ]))
        #expect(result.solids == 2)
        let centre = millimetres(result.massProperties.centerOfMass)
        #expect(abs(centre.x) < 1e-9 && abs(centre.y) < 1e-9 && abs(centre.z - 15) < 1e-9, "\(centre)")
        expect(moments(result), [1_300_000, 10_100_000, 10_600_000], "pair")
        await engine.stop()
    }
}
