import Foundation
import Testing

@testable import CrucibleFlow

/// The NACA section's case: its shape is NASA's closed one, its files hold the grid and the free stream at the angle asked; on
/// OpenFOAM a coarse grid lifts as the tunnel measured.
@Suite struct FoamAirfoilTests {
    private static let coarse = FoamAirfoil.Setup(
        thickness: 0.12, angle: 4, reynolds: 6e6, surface: 64, wake: 48, normal: 96, wall: 4e-6, iterations: 3000, processes: 4)

    @Test func theSectionClosesSharpAtItsChord() {
        #expect(FoamAirfoil.halfThickness(at: 0, thickness: 0.12) == 0)
        #expect(abs(FoamAirfoil.halfThickness(at: 1, thickness: 0.12)) < 1e-9)
        // NASA: the closed NACA 0012 is "approximately 11.894 %" thick (by its formula 11.897 %).
        let thickest = stride(from: 0.0, through: 1, by: 1e-4).map { 2 * FoamAirfoil.halfThickness(at: $0, thickness: 0.12) }.max() ?? 0
        #expect(abs(thickest - 0.11894) < 1e-4, "\(thickest)")
    }

    @Test func theSectionRunsRoundFromEdgeToEdge() {
        // From the lower trailing edge round the leading edge to the upper one; the normals ahead at the leading edge and 8.07°
        // back from the vertical at the trailing edge, the wedge's half angle.
        let section = FoamAirfoil.section(thickness: 0.12, cells: 32)
        #expect(section.points.count == 65 && section.normals.count == 65)
        #expect(section.points[0] == SIMD2(1, 0) && section.points[32] == SIMD2(0, 0) && section.points[64] == SIMD2(1, 0))
        #expect(section.normals[32] == 180 && abs(section.normals[64] - 81.93) < 0.01 && abs(section.normals[0] - 278.07) < 0.01, "\(section.normals[64])")
        #expect(zip(section.normals, section.normals.dropFirst()).allSatisfy { $0 > $1 })
    }

    @Test func theCaseHoldsTheGridAndTheStreamAtItsAngle() throws {
        var setup = Self.coarse
        setup.angle = 10
        let files = FoamAirfoil(setup).caseFiles().files
        #expect(["points", "faces", "owner", "neighbour", "boundary"].allSatisfy { files["constant/polyMesh/\($0)"] != nil })
        #expect(files["system/blockMeshDict"] == nil)
        let stream = "(\(cos(10 * Double.pi / 180)) \(sin(10 * Double.pi / 180)) 0)"
        #expect(try #require(files["0/U"]).contains("freestreamValue uniform \(stream)"))
        let control = try #require(files["system/controlDict"])
        #expect(control.contains("dragDir \(stream)") && control.contains("liftDir (\(-sin(10 * Double.pi / 180)) \(cos(10 * Double.pi / 180)) 0)"))
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func aCoarseSectionLiftsAsTheTunnelMeasured() async throws {
        // NACA 0012 at 4°, Re 6 million: Ladson's tripped sets, interpolated to 4°, give a lift of 0.428 and a drag of 0.0082 at
        // Mach 0.15; a coarse grid of 21 thousand cells comes within 5 % of the lift and 25 % of the drag.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-airfoil-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        // Two minutes on a quiet Mac; the time allowed is for one busy with other runs.
        let found = try await FoamAirfoil(Self.coarse).solve(engine: FoamEngine(), in: directory, timeout: 1800)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("processor3").path), "not split over four processes")
        #expect(abs(found.lift / 0.428 - 1) < 0.05, "\(found)")
        #expect(abs(found.drag / 0.0082 - 1) < 0.25, "\(found)")
    }
}
