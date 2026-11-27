import Foundation
import Testing

@testable import CrucibleFlow

/// A cylinder in a stream and a cylinder moving through still fluid, on pimpleFoam: the ring of a mesh, the two cases, the force
/// read from the solver's table, and the two runs, which must tell the same drag.
@Suite(.serialized) struct FoamCylinderTests {
    private func cylinder(_ frame: FoamCylinder.Frame, around: Int = 40, outward: Int = 80, duration: Double = 60) -> FoamCylinder {
        FoamCylinder(.init(radius: 0.5, speed: 1, viscosity: 0.05, frame: frame, around: around, outward: outward, duration: duration))
    }

    @Test func theMeshIsARingOfFourBlocks() throws {
        // The corners on the diagonals, at the cylinder (0.5 m: ±0.3536) and 40 radii out (20 m: ±14.14); each block a quarter, its
        // cells growing outward by 6 % each: the last 1.06⁷⁹ = 99.8 times the first; arcs between the corners through the axes.
        let mesh = try #require(cylinder(.stream).caseFiles().files["system/blockMeshDict"])
        #expect(mesh.contains("(0.353553390593 0.353553390593 0)\n(0.353553390593 0.353553390593 1)\n(-0.353553390593 0.353553390593 0)"), "\(mesh.prefix(600))")
        #expect(mesh.contains("(14.1421356237 14.1421356237 0)") && mesh.contains("(14.1421356237 -14.1421356237 1)"))
        #expect(mesh.contains("hex (0 8 10 2 1 9 11 3) (80 40 1) simpleGrading (99.80754102 1 1)") && mesh.contains("hex (6 14 8 0 7 15 9 1) (80 40 1) simpleGrading (99.80754102 1 1)"), "\(mesh)")
        #expect(mesh.contains("arc 0 2 (3.06161699787e-17 0.5 0)") && mesh.contains("arc 8 10 (1.22464679915e-15 20 0)") && mesh.contains("arc 6 0 (0.5 -1.22464679915e-16 0)"))
        #expect(mesh.contains("body { type wall; faces ((0 1 3 2) (2 3 5 4) (4 5 7 6) (6 7 1 0)); }") && mesh.contains("far { type patch; faces ((8 10 11 9) (10 12 13 11) (12 14 15 13) (14 8 9 15)); }"))
        #expect(mesh.contains("sides { type empty; faces ((0 2 10 8) (1 9 11 3) "))
    }

    @Test func theStreamComesToAStillCylinder() throws {
        // The fluid streams at 1 m/s: it comes in with that at the far side and leaves at the far pressure; the cylinder holds it;
        // the mesh stays where it is.
        let files = cylinder(.stream).caseFiles().files
        let velocity = try #require(files["0/U"])
        #expect(velocity.contains("internalField uniform (1.0 0 0);") && velocity.contains("body { type fixedValue; value uniform (0 0 0); }"), "\(velocity)")
        #expect(velocity.contains("far { type inletOutlet; inletValue uniform (1.0 0 0); value uniform (1.0 0 0); }"))
        #expect(files["0/p"]?.contains("far { type outletInlet; outletValue uniform 0; value uniform 0; }") == true && files["constant/dynamicMeshDict"] == nil)
        #expect(files["constant/transportProperties"]?.contains("nu 0.05;") == true && files["constant/turbulenceProperties"]?.contains("simulationType laminar;") == true)
        let control = try #require(files["system/controlDict"])
        #expect(control.contains("application pimpleFoam;") && control.contains("endTime 60.0;") && control.contains("deltaT 0.005;") && control.contains("maxDeltaT 0.05;"))
        #expect(control.contains("forces { type forces; libs (forces); patches (body); rho rhoInf; rhoInf 1;"))
    }

    @Test func theCylinderMovesThroughStillFluid() throws {
        // The fluid is still and the whole mesh goes along −x at 1 m/s; the cylinder's wall moves with it.
        let files = cylinder(.moving).caseFiles().files
        let velocity = try #require(files["0/U"]), motion = try #require(files["constant/dynamicMeshDict"])
        #expect(velocity.contains("internalField uniform (0 0 0);") && velocity.contains("body { type movingWallVelocity; value uniform (0 0 0); }"), "\(velocity)")
        #expect(velocity.contains("far { type inletOutlet; inletValue uniform (0 0 0); value uniform (0 0 0); }"))
        #expect(motion.contains("motionSolver solidBody;") && motion.contains("solidBodyMotionFunction linearMotion;") && motion.contains("velocity (-1.0 0 0);"), "\(motion)")
        #expect(motion.contains("dynamicFvMesh dynamicMotionSolverFvMesh;") && motion.contains("motionSolverLibs (fvMotionSolvers);"))
    }

    @Test func theForceIsTheLastRowsAlongTheStream() throws {
        let table = """
            # Force
            # Time            \ttotal_x total_y total_z\tpressure_x pressure_y pressure_z\tviscous_x viscous_y viscous_z
            0.1          3.08e+00 -2.8e-04 8.9e-14 1.5e+00 -1.9e-04 -2.5e-22 1.5e+00 -8.2e-05 8.9e-14
            59.9348            1.0377244161e+00 5.6e-09 5.1e-14 6.2e-01 3.1e-09 -1.2e-20 4.1e-01 2.4e-09 5.1e-14

            """
        #expect(try FoamCylinder.drag(forces: table) == 1.0377244161)
        #expect(throws: FoamEngine.Failure("the forces' table has no rows")) { try FoamCylinder.drag(forces: "# Force\n# Time total_x\n") }
        #expect(throws: FoamEngine.Failure("the forces' table's last row has no force")) { try FoamCylinder.drag(forces: "# Force\n0.1 3.08 2.0\n") }
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func movingThroughStillFluidDragsAsTheStreamDoes() async throws {
        // Re 20 on a coarse ring, followed for 20 s from rest in both tellings: the drag coefficients agree within 0.5 %, and are near
        // the 2.05 of the steady flow at Re 20 (Tritton 1959), still falling toward it: between 2 and 2.4.
        var drags: [Double] = []
        for frame in [FoamCylinder.Frame.stream, .moving] {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-cylinder-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            drags.append(try await cylinder(frame, around: 20, outward: 40, duration: 20).solve(engine: FoamEngine(), in: directory, timeout: 600))
        }
        #expect(abs(drags[1] / drags[0] - 1) < 0.005, "\(drags)")
        #expect(drags[0] > 2 && drags[0] < 2.4, "\(drags)")
    }
}
