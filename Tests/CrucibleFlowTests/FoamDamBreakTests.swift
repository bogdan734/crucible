import Foundation
import Testing

@testable import CrucibleFlow

private let foamIsThere = FoamEngine.isAvailable()

/// Martin and Moyce's column of water collapsing on a plane, solved by OpenFOAM's interFoam, against their surge front; the run waits
/// for `vendor/openfoam/OpenFOAM-v2606.app`.
@Suite(.serialized) struct FoamDamBreakTests {
    private struct Measured: Decodable {
        let front: [[Double]]
    }

    @Test func theFrontIsTheNoseOfTheWaterNearTheFloor() {
        // 8 cells to a, the tank 80 × 32 cells. On the floor the water ends a third into cell 19 past its centre (Z 2.479), a row up at
        // the centre of cell 20 (Z 2.5625): the nose. Three rows up, past a quarter of a, a splash reaches Z 5, which is no front.
        var alpha = [Double](repeating: 0, count: 80 * 32)
        for i in 0...18 { alpha[i] = 1 }
        alpha[19] = 0.75
        for i in 0...19 { alpha[80 + i] = 1 }
        alpha[80 + 20] = 0.5
        for i in 0...39 { alpha[160 + i] = 1 }
        #expect(abs(FoamDamBreak.front(alpha, cellsPerA: 8) - 2.5625) < 1e-12)
        alpha[80 + 20] = 0
        #expect(abs(FoamDamBreak.front(alpha, cellsPerA: 8) - 20.0 / 8) < 1e-12, "the row above ends at the face of its cell 19")
    }

    @Test func theColumnStandsAgainstTheWallTwiceAsHighAsWide() throws {
        let text = try #require(FoamDamBreak.caseFiles(cellsPerA: 8).files["0/alpha.water"])
        let water = try FoamCase.cellValues(text, count: 80 * 32)
        #expect(water.filter { $0 == 1 }.count == 8 * 16 && water.filter { $0 == 0 }.count == 80 * 32 - 8 * 16)
        #expect(water[7] == 1 && water[8] == 0 && water[15 * 80] == 1 && water[16 * 80] == 0, "a wide, 2a high, at the wall")
    }

    @Test(.enabled(if: foamIsThere, "vendor/openfoam/OpenFOAM-v2606.app is not installed")) func aCollapsingColumnRunsAsMartinAndMoyceMeasured() async throws {
        // 10 cells to a: T where the front reaches Z 1.67 to 7.0, shifted as theirs to 1.19 at 1.44, within 5 % of their mean (3.9 % at
        // worst), some 4 s.
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Validation/refs/martinmoyce1952.json")
        let measured = try JSONDecoder().decode(Measured.self, from: Data(contentsOf: url)).front.filter { $0[0] > 1.44 && $0[0] <= 7 }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-foam-dam-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let curve = try await FoamDamBreak.solve(engine: FoamEngine(), cellsPerA: 10, in: directory)
        let ours = FoamDamBreak.normalized(curve, at: measured.map { $0[0] })
        #expect(ours.count == measured.count, "\(ours)")
        let worst = zip(ours, measured).map { abs($0.time / $1[1] - 1) }.max() ?? .infinity
        #expect(worst < 0.05, "worst \(worst): \(ours)")
    }
}
