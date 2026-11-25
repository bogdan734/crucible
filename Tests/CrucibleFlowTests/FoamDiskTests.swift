import Foundation
import Testing
import simd

@testable import CrucibleFlow

/// A propeller's disk in a stream on simpleFoam: the wedge mesh whose cells grow away from the disk, the fan source that pushes the
/// air, the case, how the answer is read, and the run against the momentum theory.
@Suite(.serialized) struct FoamDiskTests {
    private let disk = FoamDisk(.init(radius: 0.5, speed: 10, pressureJump: 60, cellsPerRadius: 4))

    @Test func theCellsGrowAwayFromTheAxis() {
        // Four cells of 0.25 m to a metre, then six that grow to 10 m, the first of them 0.25 m again: 0.25 (1 + r + … + r⁵) = 9
        // makes each 1.7381 times the one inside it, the last 15.86 times the first.
        let radial = FoamAxialMesh.Radial(band: 1, near: 4, reach: 10, far: 6), growth = radial.ratio
        #expect(abs(0.25 * (pow(growth, 6) - 1) / (growth - 1) - 9) < 1e-9 && abs(growth - 1.7381143880983938) < 1e-9, "\(growth)")
        #expect(radial.grading == "((0.1 4 1) (0.9 6 15.8632355617))" && radial.cells == 10, "\(radial.grading)")
        let faces = radial.faces
        #expect(faces.count == 11 && Array(faces.prefix(6)) == [0, 0.25, 0.5, 0.75, 1, 1.25] && abs(faces[10] - 10) < 1e-9)
        #expect(abs((faces[7] - faces[6]) / (faces[6] - faces[5]) - growth) < 1e-9 && abs((faces[10] - faces[9]) / (faces[9] - faces[8]) - growth) < 1e-6)
        // With no far cells the near ones go all the way, alike.
        let plain = FoamAxialMesh.Radial(band: 3, near: 4, reach: 2, far: 0)
        #expect(plain.grading == "1" && plain.faces == [0, 0.5, 1, 1.5, 2] && plain.cells == 4)
    }

    @Test func theStationsStretchToTheirEnd() {
        // Steps of 1, 2 and 4 from 0; a fourth of 8 would overshoot 10 by far, so the last point is 10 itself. Backwards the same.
        #expect(FoamAxialMesh.stretched(from: 0, first: 1, ratio: 2, to: 10) == [1, 3, 7, 10])
        #expect(FoamAxialMesh.stretched(from: 0, first: 1, ratio: 2, to: -4) == [-1, -4])
        // A step and a half is left as one cell; a little more is two.
        #expect(FoamAxialMesh.stretched(from: 0, first: 1, ratio: 1, to: 2.5) == [1, 2.5] && FoamAxialMesh.stretched(from: 0, first: 1, ratio: 1, to: 2.6) == [1, 2, 2.6])
    }

    @Test func aZoneIsAColumnOfCellsAndItsFront() {
        // topoSet picks the cells whose middles are in a cylinder on the axis, and the faces within the slack of its first end.
        #expect(
            FoamAxialMesh.zone("fan", from: 0.5, to: 0.75, radius: 0.2, slack: 0.01) == """
                { name fan; type cellSet; action new; source cylinderToCell; p1 (0.5 0 0); p2 (0.75 0 0); radius 0.2; }
                { name fan; type cellZoneSet; action new; source setToCellZone; set fan; }
                { name fanFaces; type faceSet; action new; source cylinderToFace; p1 (0.49 0 0); p2 (0.51 0 0); radius 0.2; }
                { name fanFaces; type faceZoneSet; action new; source setToFaceZone; faceSet fanFaces; }
                """)
        #expect(FoamAxialMesh.sector == 72)
    }

    @Test func theFanIsAForceInItsZone() throws {
        // OpenFOAM's fanMomentumSource: the curve as a table of flow and pressure, the axis, the zone's thickness and the density.
        let fan = FoamFanSource(
            name: "fan", curve: [.init(flow: 0, pressure: 30), .init(flow: 0.0004, pressure: 0)], direction: [0, 0, -1], thickness: 0.025, density: 1.2)
        #expect(
            fan.entry == """
                fan
                {
                    type fanMomentumSource;
                    selectionMode cellZone;
                    cellZone fan;
                    faceZone fanFaces;
                    fanCurve table ((0 30) (0.0004 0));
                    flowDir (0 0 -1);
                    thickness 0.025;
                    rho 1.2;
                }
                """)
        // The solver writes the flow and the pressure gradient over the density; the pressure is that times thickness and density.
        let time = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-fan-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: time) }
        try FileManager.default.createDirectory(at: time.appendingPathComponent("uniform"), withIntermediateDirectories: true)
        try "FoamFile { class dictionary; }\ngradient        800.5;\nflow_rate       0.000125;\n".write(to: time.appendingPathComponent("uniform/fanProperties"), atomically: true, encoding: .utf8)
        let found = try fan.read(under: time)
        #expect(found.flow == 0.000125 && abs(found.pressure - 800.5 * 0.025 * 1.2) < 1e-12)
        try "gradient 800.5;\n".write(to: time.appendingPathComponent("uniform/fanProperties"), atomically: true, encoding: .utf8)
        #expect(throws: FoamEngine.Failure("\(time.path)/uniform/fanProperties has no flow_rate")) { try fan.read(under: time) }
    }

    @Test func theDiskSitsInAStreamOfCellsThatGrowAway() throws {
        // A disk of half a metre on four cells to its radius: cells of 0.125 m from a metre ahead of it to four behind, the disk's front
        // at 0, growing to 10 m ahead and 20 behind; from the axis eight cells to a metre and ten more growing to 10 m.
        let stations = disk.stations, front = try #require(stations.firstIndex(of: 0))
        #expect(stations.first == -10 && stations.last == 20 && zip(stations, stations.dropFirst()).allSatisfy { $0 < $1 })
        #expect(abs(stations[front - 8] + 1) < 1e-12 && abs(stations[front + 32] - 4) < 1e-12)
        #expect((front - 8..<front + 32).allSatisfy { abs(stations[$0 + 1] - stations[$0] - 0.125) < 1e-12 })
        #expect(abs(stations[front - 8] - stations[front - 9] - 0.125) < 1e-12 && abs(stations[front - 9] - stations[front - 10] - 0.135) < 1e-12)
        #expect(abs(stations[front + 33] - stations[front + 32] - 0.125) < 1e-12 && abs(stations[front + 34] - stations[front + 33] - 0.13125) < 1e-12)
        #expect(disk.radial == FoamAxialMesh.Radial(band: 1, near: 8, reach: 10, far: 10))
        // The disk is the column behind the front, pushing 60 Pa whatever passes.
        let source = disk.source
        #expect(source.name == "disk" && source.direction == SIMD3(1, 0, 0) && abs(source.thickness - 0.125) < 1e-12 && source.density == 1.2)
        #expect(source.curve == [.init(flow: 0, pressure: 60), .init(flow: 1e9, pressure: 60)])
    }

    @Test func theCaseIsAStreamWithALayerThatPushes() throws {
        let files = disk.caseFiles().files
        let mesh = try #require(files["system/blockMeshDict"])
        #expect(mesh.contains("(1 18 1) simpleGrading (1 ((0.1 8 1) (0.9 10 21.512858907)) 1)"), "\(mesh.prefix(3000))")
        #expect(mesh.contains("outer { type patch; faces (") && mesh.contains("axis { type empty; faces (") && mesh.contains("front { type wedge; faces ("))
        #expect(mesh.contains("(-10 0 0) (-10 9.99048221582 -0.436193873653) (-10 9.99048221582 0.436193873653)"), "\(mesh.prefix(400))")
        let sets = try #require(files["system/topoSetDict"])
        #expect(sets.contains("source cylinderToCell; p1 (0 0 0); p2 (0.125 0 0); radius 0.5; }") && sets.contains("source cylinderToFace; p1 (-0.03125 0 0); p2 (0.03125 0 0); radius 0.5; }"), "\(sets)")
        #expect(sets.contains("{ name disk; type cellZoneSet;") && sets.contains("{ name diskFaces; type faceZoneSet;"))
        let options = try #require(files["constant/fvOptions"])
        #expect(options.contains("cellZone disk;") && options.contains("faceZone diskFaces;") && options.contains("fanCurve table ((0 60) (1000000000 60));"))
        #expect(options.contains("flowDir (1 0 0);") && options.contains("thickness 0.125;") && options.contains("rho 1.2;"), "\(options)")
        // The stream comes at 10 m/s and leaves at the far air's pressure; the outer side slips; no turbulence; 3000 iterations.
        let velocity = try #require(files["0/U"]), pressure = try #require(files["0/p"])
        #expect(velocity.contains("internalField uniform (10.0 0 0);") && velocity.contains("inlet { type fixedValue; value uniform (10.0 0 0); }") && velocity.contains("outer { type slip; }"))
        #expect(velocity.contains("outlet { type inletOutlet; inletValue uniform (10.0 0 0); value uniform (10.0 0 0); }"))
        #expect(pressure.contains("inlet { type zeroGradient; } outlet { type fixedValue; value uniform 0; } outer { type slip; }"))
        #expect(files["constant/turbulenceProperties"]?.contains("simulationType laminar;") == true && files["constant/transportProperties"]?.contains("nu 1.5e-05;") == true)
        let control = try #require(files["system/controlDict"]), solution = try #require(files["system/fvSolution"])
        #expect(control.contains("application simpleFoam;") && control.contains("endTime 3000;") && control.contains("writeInterval 3000;") && control.contains("writeFormat ascii;"))
        #expect(solution.contains("consistent yes;") && solution.contains("equations { U 0.9; \".*\" 0.8; }"))
        #expect(files["system/fvSchemes"]?.contains("div(phi,U) bounded Gauss linearUpwind grad(U);") == true)
        // A jet that sets still air going is let to change slowly.
        let gentle = FoamIncompressible.solution(gently: true)
        #expect(gentle.contains("consistent no;") && gentle.contains("fields { p 0.3; } equations { U 0.6; \".*\" 0.5; }"))
    }

    @Test func theAnswerIsReadFromTheFlowAndTheWake() throws {
        // The stream untouched: nothing is pushed. Then the section 8 m behind the disk carries 12 m/s in its first two cells, out to
        // 0.25 m, and its pressure over the density is 0.5 above the entry's 0.1 everywhere: the air there carries
        // 1.2 π 0.25² · 12 · 2 N more, and the pressure holds 1.2 π 10² · 0.4 N against it.
        let stations = disk.stations, rows = disk.radial.cells, columns = stations.count - 1
        var velocity = [Double](repeating: 10, count: columns * rows), pressure = [Double](repeating: 0, count: columns * rows)
        let still = disk.read(velocity: velocity, pressure: pressure, flow: 0.1)
        #expect(still.thrust == 0 && still.wake == 10 && abs(still.through - 0.1 * 72 / (.pi * 0.25)) < 1e-12)
        let behind = try #require((0..<columns).first { stations[$0] < 8 && stations[$0 + 1] >= 8 })
        for row in 0..<rows {
            pressure[row] = 0.1
            pressure[behind * rows + row] = 0.5
            if row < 2 { velocity[behind * rows + row] = 12 }
        }
        let pushed = disk.read(velocity: velocity, pressure: pressure, flow: 0.1)
        #expect(pushed.wake == 12 && abs(pushed.thrust - 1.2 * .pi * (0.0625 * 24 + 100 * 0.4)) < 1e-9, "\(pushed)")
        // The wake's speed is the axis's own cell's.
        velocity[behind * rows] = 13
        #expect(disk.read(velocity: velocity, pressure: pressure, flow: 0.1).wake == 13)
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func aDiskSpeedsTheAirAsTheMomentumTheorySays() async throws {
        // The disk on eight cells to its radius, adding one dynamic pressure of the stream: 12.07 m/s through it within 4 %, 14.14 m/s
        // in the wake within 1 %, and the air shows the 47.12 N it was pushed with within 1 %.
        let coarse = FoamDisk(.init(radius: 0.5, speed: 10, pressureJump: 60, cellsPerRadius: 8, iterations: 1500))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-disk-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await coarse.solve(engine: FoamEngine(), in: directory, timeout: 600)
        let theory = ActuatorDisk(thrust: 60 * .pi * 0.25, area: .pi * 0.25, density: 1.2, speed: 10)
        #expect(abs(found.through / theory.through - 1) < 0.04, "\(found.through) m/s through")
        #expect(abs(found.wake / theory.wake - 1) < 0.01, "\(found.wake) m/s behind")
        #expect(abs(found.thrust / theory.thrust - 1) < 0.01, "\(found.thrust) N")
    }
}
