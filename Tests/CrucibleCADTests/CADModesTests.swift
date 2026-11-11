import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// How a part vibrates, solved by CalculiX's eigenvalue step on the mesh gmsh makes, both run by FreeCAD, against beam theory.
/// The suite waits for `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADModesTests {
    private let engine = CADEngine()
    private let beam = CADRecipe(features: [.box("beam", size: [200, 10, 10])])
    /// 200 mm long, 10 wide and 5 thick: it bends flat and on edge at different frequencies, so every mode has a way it moves.
    private let strip = CADRecipe(features: [.box("strip", size: [200, 10, 5])])

    private func steel() throws -> CADMaterial { try #require(CADMaterials.named("steel")) }

    /// sqrt(E I / (rho A L^4)) of a steel bar 200 mm long, `width` wide across the bending and `depth` along it, metres; 1/s.
    private func stiffness(width: Double = 0.01, depth: Double = 0.01) throws -> Double {
        let steel = try steel()
        return (steel.youngs * width * pow(depth, 3) / 12 / (steel.density * width * depth * pow(0.2, 4))).squareRoot()
    }

    @Test func aCantileverRingsAsEulerBernoulliSays() async throws {
        // Held at x = 0: f = (beta L)^2 / (2 pi) sqrt(E I / (rho A L^4)), beta L = 1.875104 and 4.694091. Bent flat (along z) the strip is
        // half as stiff for its mass as bent on edge (along y), so the modes go flat, edge, flat, edge.
        let flat = try stiffness(depth: 0.005), edge = try stiffness(width: 0.005, depth: 0.01)
        let wanted: [(hertz: Double, way: Int, slope: Double, half: Double)] = [
            (pow(1.875104, 2) / (2 * .pi) * flat, 2, 1.377, 0.0025), (pow(1.875104, 2) / (2 * .pi) * edge, 1, 1.377, 0.005),
            (pow(4.694091, 2) / (2 * .pi) * flat, 2, 4.781, 0.0025), (pow(4.694091, 2) / (2 * .pi) * edge, 1, 4.781, 0.005),
        ]
        let found = try await engine.modes(strip, study: CADModeStudy(material: try steel(), supports: [CADRegion(face: "left")], count: 4, meshSize: 2.5))
        #expect(found.modes.count == 4)
        for (mode, wanted) in zip(found.modes, wanted) {
            #expect(abs(mode.hertz - wanted.hertz) / wanted.hertz < 0.03, "\(mode.hertz) Hz against \(wanted.hertz)")
            // The free end turns as it moves, so its edge, the line that moves most, moves a little along the strip too: the slope
            // there is 1.377 and 4.781 times w / L in the first two shapes of a cantilever, `half` the thickness from the middle.
            let tilt = wanted.slope * wanted.half / 0.2, along = tilt / (1 + tilt * tilt).squareRoot()
            #expect(abs(abs(mode.direction[wanted.way]) - 1 / (1 + tilt * tilt).squareRoot()) < 0.01, "\(mode.direction): across along axis \(wanted.way)")
            #expect(abs(abs(mode.direction.x) - along) < 0.01, "\(mode.direction) against \(along) along the strip")
            #expect(abs(mode.movesMostAt.x - 0.2) < 1e-6, "the free end moves most: \(mode.movesMostAt)")
        }
        #expect(abs(found.mass - 0.0785) < 1e-6 && found.elements > 1000, "\(found.mass) kg, \(found.elements) elements")
        await engine.stop()
    }

    @Test func aFreeBeamBendsAsAFreeFreeBeamDoes() async throws {
        // Held nowhere: the beam moving as a whole is no mode looked for, and the first two are free-free bending, beta L = 4.730041.
        let first = pow(4.730041, 2) / (2 * .pi) * (try stiffness())
        let found = try await engine.modes(beam, study: CADModeStudy(material: try steel(), count: 2))
        #expect(found.modes.count == 2)
        for mode in found.modes {
            #expect(abs(mode.hertz - first) / first < 0.03, "\(mode.hertz) Hz against \(first)")
        }
        await engine.stop()
    }
}
