import Foundation
import Testing
import simd

@testable import CrucibleCAD

private let engineIsThere = CADEngine.isAvailable()

/// When a pressed part bows out, solved by CalculiX's buckling step on the mesh gmsh makes, both run by FreeCAD, against Euler.
/// The suite waits for `vendor/FreeCAD.app`.
@Suite(.serialized, .enabled(if: engineIsThere, "vendor/FreeCAD.app is not installed")) struct CADBucklingTests {
    private let engine = CADEngine()
    private let column = CADRecipe(features: [.box("column", size: [10, 10, 200])])

    private func steel() throws -> CADMaterial { try #require(CADMaterials.named("steel")) }

    /// The column held at its foot and pushed along its length at its top by `newtons`, down for positive.
    private func pressed(_ newtons: Double) throws -> CADStudy {
        CADStudy(
            material: try steel(), supports: [CADRegion(face: "bottom")], loads: [CADLoad(region: CADRegion(face: "top"), force: [0, 0, -newtons])],
            meshSize: 2.5)
    }

    @Test func aColumnHeldAtItsFootBucklesAtEulersLoad() async throws {
        // 10 x 10 x 200 mm of steel, its top free: pi^2 E I / (4 L^2) = 10.8 kN, so 1 kN has to grow 10.8 times. The section is square,
        // so it bows as readily one way as the other, and the first two modes have one factor.
        let steel = try steel()
        let euler = pow(Double.pi, 2) * steel.youngs * pow(0.01, 4) / 12 / (4 * pow(0.2, 2))
        let found = try await engine.buckling(column, study: try pressed(1000), count: 2)
        #expect(found.modes.count == 2)
        for mode in found.modes {
            #expect(abs(mode.factor - euler / 1000) / (euler / 1000) < 0.03, "\(mode.factor) against \(euler / 1000)")
            #expect(abs(mode.direction.z) < 0.1 && abs(simd_length(mode.direction) - 1) < 1e-9, "it bows sideways: \(mode.direction)")
            #expect(abs(mode.movesMostAt.z - 0.2) < 1e-6, "the free top moves most: \(mode.movesMostAt)")
        }
        #expect(found.elements > 1000, "\(found.elements) elements")
        await engine.stop()
    }

    @Test func aColumnPushedFarPastEulersLoadIsToldItsFactorBelowOne() async throws {
        // 100 kN on the same column: it buckles at 0.108 of that, and the solver, left alone, finds factors near 1 first and lost this one.
        let found = try await engine.buckling(column, study: try pressed(100_000), count: 1)
        let factor = try #require(found.modes.first?.factor)
        #expect(abs(factor - 0.10795) / 0.10795 < 0.03, "\(factor)")
        await engine.stop()
    }

    @Test func aColumnBucklesUnderItsOwnWeightAsGreenhillSays() async throws {
        // Held at its foot with nothing on it but its weight, a column bows when q L^3 = 7.837 E I (Greenhill, 1881): this one at about
        // 22 300 times its weight.
        let steel = try steel()
        let wanted = 7.837 * steel.youngs * pow(0.01, 4) / 12 / (steel.density * 9.80665 * 1e-4 * pow(0.2, 3))
        let study = CADStudy(material: steel, supports: [CADRegion(face: "bottom")], loads: [], gravity: SIMD3(0, 0, -9.80665), meshSize: 2.5)
        let factor = try #require(try await engine.buckling(column, study: study, count: 1).modes.first?.factor)
        #expect(abs(factor - wanted) / wanted < 0.03, "\(factor) against \(wanted)")
        await engine.stop()
    }

    @Test func aColumnPulledBucklesOnlyIfThePullWereAPush() async throws {
        // Pulled, the column straightens: the factor comes out below 0, the load reversed. Its size is no reversed Euler load (10.8):
        // CalculiX does not find those, so only the sign is told.
        let found = try await engine.buckling(column, study: try pressed(-1000), count: 1)
        let factor = try #require(found.modes.first?.factor)
        #expect(factor < 0, "\(factor)")
        await engine.stop()
    }
}
