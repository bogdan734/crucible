import Foundation
import Testing
import simd

@testable import CrucibleFlow

/// Fans in the tunnel's air on OpenFOAM: how finely the mesh is cut round them, the cells and faces topoSet picks for each, the push
/// spread over the cubes it got, and what each settled at read back.
@Suite struct FoamFansTests {
    private func external(_ fans: [FoamExternal.Fan]) -> FoamExternal {
        var setup = FoamExternal.Setup(
            surface: "", speed: 5, viscosity: 1.5e-5, flow: .turbulent(intensity: 0.002, viscosityRatio: 10), low: [-2, -1, -1], high: [4, 1, 1], air: [-1.9, 0, 0],
            cell: 0.06, surfaceLevel: 5, near: (low: [-0.2, -0.2, -0.2], high: [1, 0.2, 0.2], level: 3), layers: 0, area: 0.04, length: 0.2, iterations: 100, processes: 1)
        setup.fans = fans
        return FoamExternal(setup)
    }

    private func fan(radius: Double = 0.06, hub: Double = 0, depth: Double = 0.025, direction: SIMD3<Double> = [1, 0, 0]) throws -> FoamExternal.Fan {
        FoamExternal.Fan(name: "fan0", centre: [-1, 0, 0], direction: direction, radius: radius, hub: hub, depth: depth, curve: try FanCurve.linear(freeFlow: 0.03, shutOff: 30))
    }

    @Test func aFansCellsAreAsFineAsItNeeds() throws {
        // Cubes of 60 mm. A fan of 120 mm, 25 mm deep, wants 32 across it, 3.75 mm, more than 4 through it: halved four times. A
        // fan of a metre, 0.1 m deep, wants 4 through its depth, 25 mm: twice. A fan of a centimetre would want eight halvings, and
        // gets the five the bodies' surface has; one as large as a house, none.
        let air = external([])
        let (desk, large, tiny, house) = (try fan(), try fan(radius: 0.5, depth: 0.1), try fan(radius: 0.005, depth: 0.002), try fan(radius: 5, depth: 1))
        #expect(air.level(of: desk) == 4 && air.level(of: large) == 2 && air.level(of: tiny) == 5 && air.level(of: house) == 0)
        // A fan of 120 mm that is 0.1 m deep still wants its 32 cubes across: four halvings, not the two its depth would do with.
        #expect(air.level(of: try fan(depth: 0.1)) == 4)
        let hubbed = try fan(hub: 0.02)
        #expect(abs(desk.area - .pi * 0.0036) < 1e-12 && abs(hubbed.area - .pi * 0.0032) < 1e-12)
    }

    @Test func theMeshIsCutFinerRoundEachFan() throws {
        // A cylinder of fine cells round the fan, three of its cubes of 3.75 mm wider and longer each way.
        let mesh = try #require(external([try fan()]).meshFiles().files["system/snappyHexMeshDict"])
        #expect(mesh.contains("fan0Air { type searchableCylinder; point1 (-1.02375 0.0 0.0); point2 (-0.97625 0.0 0.0); radius 0.07125; }"), "\(mesh.prefix(900))")
        #expect(mesh.contains("refinementRegions { near { mode inside; levels ((1e15 3)); } fan0Air { mode inside; levels ((1e15 4)); } }"))
        // Without fans the mesh is as it was.
        let plain = try #require(external([]).meshFiles().files["system/snappyHexMeshDict"])
        #expect(plain.contains("refinementRegions { near { mode inside; levels ((1e15 3)); } }") && !plain.contains("searchableCylinder"))
    }

    @Test func aCaseWithFansRunsToItsLastIteration() throws {
        // A settled flow ends a run early; a fan's source tells its flow only with the run's last iteration, so with fans the run
        // is not let to end before it. Air with no solid in it has no forces to tell.
        let (with, without) = (external([try fan()]).caseFiles().files, external([]).caseFiles().files)
        #expect(with["system/fvSolution"]?.contains("residualControl") == false && without["system/fvSolution"]?.contains("residualControl { p 1e-5; U 1e-6; \"(k|omega)\" 1e-6; }") == true)
        #expect(with["system/controlDict"]?.contains("forceCoeffs") == false && with["system/controlDict"]?.contains("functions") == true)
        var solid = external([]).setup
        solid.surface = FoamSurface.sphere(radius: 0.1, subdivisions: 1)
        #expect(FoamExternal(solid).caseFiles().files["system/controlDict"]?.contains("type forceCoeffs;") == true)
        #expect(!FoamIncompressible.solution(gently: false).contains("residualControl") && !FoamIncompressible.solution(gently: true).contains("residualControl"))
    }

    @Test func topoSetPicksTheRingAndTheFacesRoundIt() throws {
        // A fan with a hub of 40 mm blowing up: the cells whose middles are in the ring between its two ends, 12.5 mm either side
        // of its middle, as a zone; and the faces that have one of those cells on one side only, as another.
        let sets = external([try fan(hub: 0.02, direction: [0, 0, 1])]).fanSets
        #expect(
            sets == """
                actions
                (
                { name fan0; type cellSet; action new; source cylinderToCell; point1 (-1.0 0.0 -0.0125); point2 (-1.0 0.0 0.0125); radius 0.06; innerRadius 0.02; }
                { name fan0; type cellZoneSet; action new; source setToCellZone; set fan0; }
                { name fan0Faces; type faceSet; action new; source cellToFace; set fan0; option outside; }
                { name fan0Faces; type faceZoneSet; action new; source setToFaceZone; faceSet fan0Faces; }
                );
                """, "\(sets)")
    }

    @Test func thePushIsSpreadOverTheCubesTheRingGot() throws {
        // topoSet put 1206 cubes of 3.75 mm in the ring: 63.6 cm³, which over the ring's π 0.06² m² is 5.62 mm of thickness in
        // place of the 25 mm asked. Over that thickness the fan's curve pushes, with the air's density.
        let log = "Created cellSet fan0\n    Applying source cylinderToCell\n    cellSet fan0 now size 1206\nCreated faceSet fan0Faces\n    faceSet fan0Faces now size 900\n"
        let sources = try external([try fan()]).fanSources(sets: log, density: 1.2)
        #expect(sources.count == 1 && sources[0].name == "fan0" && sources[0].direction == SIMD3(1, 0, 0) && sources[0].density == 1.2)
        #expect(abs(sources[0].thickness - 0.005623267422914817) < 1e-12 && sources[0].curve == [.init(flow: 0, pressure: 30), .init(flow: 0.03, pressure: 0)])
        // A fan that got no cells stands outside the air or inside a body.
        let failure = FoamEngine.Failure("the fan fan0 has no cells of air in it: it stands outside the tunnel's air or inside a body")
        #expect(throws: failure) { try external([try fan()]).fanSources(sets: "cellSet fan0 now size 0\n", density: 1.2) }
        #expect(throws: failure) { try external([try fan()]).fanSources(sets: "cellSet other now size 12\n", density: 1.2) }
        let none = try external([]).fanSources(sets: "", density: 1.2)
        #expect(none.isEmpty)
    }

    @Test func whatAFanSettledAtIsReadWhereTheSolverWroteIt() throws {
        // The solver writes each fan's flow and pressure gradient with its last time: in the case, in the first process's folder
        // of a run split among processes, or under a region's name.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-fans-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = FoamFanSource(name: "fan0", curve: [], direction: [1, 0, 0], thickness: 0.005, density: 1.2)
        func write(_ folder: String, flow: Double) throws {
            let uniform = directory.appendingPathComponent(folder).appendingPathComponent("uniform")
            try FileManager.default.createDirectory(at: uniform, withIntermediateDirectories: true)
            try "gradient 2000;\nflow_rate \(flow);\n".write(to: uniform.appendingPathComponent("fan0Properties"), atomically: true, encoding: .utf8)
        }
        try write("50", flow: 0.01)
        try write("100", flow: 0.02)
        try write("processor0/100", flow: 0.03)
        try write("100/domain0", flow: 0.04)
        let alone = try FoamExternal.fanResults([source], in: directory, processes: 1)
        #expect(alone == ["fan0": .init(flow: 0.02, pressure: 2000 * 0.005 * 1.2)])
        let split = try FoamExternal.fanResults([source], in: directory, processes: 4)
        let region = try FoamExternal.fanResults([source], in: directory, processes: 1, region: "domain0")
        #expect(split["fan0"]?.flow == 0.03 && region["fan0"]?.flow == 0.04)
        // No fans, nothing to read, whatever the folder has or lacks.
        let nothing = try FoamExternal.fanResults([], in: directory.appendingPathComponent("nothing"), processes: 1)
        #expect(nothing.isEmpty)
    }
}
