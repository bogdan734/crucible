import Foundation
import Testing

@testable import CrucibleFlow

private let foamIsThere = FoamEngine.isAvailable()

/// OpenFOAM run as a process on a case written here: the lid-driven cavity at Re 100 against Ghia 1982. Waits for
/// `vendor/openfoam/OpenFOAM-v2606.app`.
@Suite(.serialized, .enabled(if: foamIsThere, "vendor/openfoam/OpenFOAM-v2606.app is not installed")) struct FoamCavityTests {
    private struct Ghia: Decodable {
        let y: [Double]
        let u: [Double]
    }

    @Test func theCavityMatchesGhia() async throws {
        // On 64 × 64 cells, u along the vertical centre line at Ghia's 17 stations within 1 % of the lid's speed (0.48 % now).
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-cavity-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let profile = try await FoamCavity.solve(engine: FoamEngine(), cells: 64, in: directory)
        #expect(profile.count == 129 && profile.first?.y == 0 && profile.last?.y == 1)
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/ghia1982_cavity_re100.json")
        let ghia = try JSONDecoder().decode(Ghia.self, from: Data(contentsOf: url))
        var worst = 0.0
        for (y, u) in zip(ghia.y, ghia.u) {
            let above = try #require(profile.firstIndex { $0.y >= y })
            let below = max(above - 1, 0), span = profile[above].y - profile[below].y
            let found = span > 0 ? profile[below].u + (profile[above].u - profile[below].u) * (y - profile[below].y) / span : profile[above].u
            worst = max(worst, abs(found - u))
        }
        #expect(worst < 0.01, "worst \(worst)")
    }

    @Test func aFailedRunSaysWhy() async throws {
        // An application on a case it cannot read fails with its log's last lines: here, that it found no controlDict.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-empty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        await #expect(throws: FoamEngine.Failure.self) { _ = try await FoamEngine().run("blockMesh", in: directory, timeout: 60) }
        do {
            _ = try await FoamEngine().run("blockMesh", in: directory, timeout: 60)
        } catch {
            #expect(error.description.hasPrefix("blockMesh failed (status 1)") && error.description.contains("system/controlDict"), "\(error)")
        }
    }

    @Test func aCancelledRunStopsItsProcess() async throws {
        // icoFoam takes some seconds on the cavity; its task cancelled after one of them ends within four, its process stopped.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-cancelled-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        try FoamCavity.caseFiles(cells: 64).write(to: directory)
        let engine = FoamEngine()
        _ = try await engine.run("blockMesh", in: directory, timeout: 120)
        let started = Date()
        let run = Task { try await engine.run("icoFoam", in: directory, timeout: 600) }
        try await Task.sleep(for: .seconds(1))
        run.cancel()
        _ = try? await run.value
        #expect(Date().timeIntervalSince(started) < 4, "\(Date().timeIntervalSince(started)) s")
    }

    @Test func aRunPastItsTimeIsSaidToBeStopped() async throws {
        // The cavity split over two processes takes some seconds; stopped after 2 s, MPI leaves with a status of its own, and
        // the run is still said to be stopped, not to have failed.
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-stopped-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        var files = FoamCavity.caseFiles(cells: 64)
        files.add("system/decomposeParDict", "numberOfSubdomains 2;\nmethod scotch;")
        try files.write(to: directory)
        let engine = FoamEngine()
        _ = try await engine.run("blockMesh", in: directory, timeout: 120)
        do {
            try await engine.run(solver: "icoFoam", processes: 2, in: directory, timeout: 2)
            Issue.record("the run ended within 2 s")
        } catch {
            #expect(error.description.hasPrefix("mpirun was stopped after 2 s"), "\(error)")
        }
    }
}
