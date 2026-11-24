import Foundation
import Testing

@testable import CrucibleFlow

/// A tank of liquid let go: where the liquid starts, how the tank's motion reaches it, what is read off its surface, and a braked
/// tank against the linear theory of waves.
@Suite(.serialized) struct FoamTankTests {
    private static let water = FoamTank.Fluid(density: 998.2, viscosity: 1.0034e-6), air = FoamTank.Fluid(density: 1.204, viscosity: 1.516e-5)

    private func tank(_ motion: FoamTank.Motion = .rest, column: FoamTank.Column? = nil, level: Double = 0.5, cells: Int = 50) -> FoamTank {
        FoamTank(.init(length: 1, height: 0.8, level: level, column: column, liquid: Self.water, air: Self.air, motion: motion, duration: 4, cells: cells))
    }

    @Test func theLiquidStartsLevelWithItsColumn() {
        // A tank 1 m by 0.8 m in cells of 0.25 by 0.2667 m, the liquid 0.1 m deep with a column 0.3 m wide and 0.4 m high at the left:
        // the bottom row holds 0.1 / 0.2667 of each cell, and the whole of the first; the second cell is in the column for a fifth of
        // its width; the row above holds the column's top half. Together 0.1 · 1 + 0.3 · 0.3 = 0.19 m² of liquid.
        let small = tank(column: .init(width: 0.3, height: 0.4), level: 0.1, cells: 4)
        let shares = small.fractions(), high = 0.8 / 3
        // The rows are as many as make the cells nearest to squares: 3.2 rows are 3, 5.6 are 6.
        #expect(small.rows == 3 && shares.count == 12 && tank(cells: 7).rows == 6)
        let expected = [1, 0.375 + 0.2 * 0.625, 0.375, 0.375, 0.5, 0.2 * 0.5, 0, 0, 0, 0, 0, 0]
        #expect(zip(shares, expected).allSatisfy { abs($0 - $1) < 1e-12 }, "\(shares)")
        #expect(abs(shares.reduce(0, +) * 0.25 * high - 0.19) < 1e-12)
        // Read back as depths: 0.4 m in the first cell, 0.1 + 0.2 · 0.3 in the second, the level beyond.
        let depths = FoamTank.depths(shares, cells: 4, rowHeight: high)
        #expect(zip(depths, [0.4, 0.16, 0.1, 0.1]).allSatisfy { abs($0 - $1) < 1e-12 }, "\(depths)")
        // With no column the liquid is level.
        #expect(FoamTank.depths(tank(level: 0.1, cells: 4).fractions(), cells: 4, rowHeight: high).allSatisfy { abs($0 - 0.1) < 1e-12 })
    }

    @Test func theTanksMotionIsABodyForce() throws {
        // A tank braked at 2 m/s² has −2 m/s² along x from the start to past the end of the 4 s; a tank shaken 1 cm either way twice a
        // second has −X ω² sin ωt, a quarter of a swing in at its largest, 1.579 m/s²; a tank at rest has no table and no source.
        let braked = try #require(tank(.brake(2)).accelerations())
        let rows = braked.split(separator: "\n").filter { $0.hasPrefix("(") && $0.count > 1 }
        #expect(rows.count == 5 && rows.allSatisfy { $0.hasSuffix("((-2 0 0) (0 0 0) (0 0 0)))") }, "\(braked)")
        #expect(rows.first?.hasPrefix("(0 ") == true && rows.last?.hasPrefix("(4.2 ") == true)
        let shaken = try #require(tank(.shake(amplitude: 0.01, frequency: 2)).accelerations()).split(separator: "\n").filter { $0.hasPrefix("(") && $0.count > 1 }
        #expect(shaken.count == 337 && shaken[10].hasPrefix("(0.125 ((-1.5791367") && shaken[30].hasPrefix("(0.375 ((1.5791367"), "\(shaken[10]) \(shaken[30])")
        #expect(tank().accelerations() == nil && tank().caseFiles().files["constant/fvOptions"] == nil)
        let files = tank(.brake(2)).caseFiles().files
        #expect(files["constant/acceleration.dat"] == braked)
        #expect(files["constant/fvOptions"]?.contains("type tabulatedAccelerationSource; active yes; timeDataFileName \"$FOAM_CASE/constant/acceleration.dat\";") == true)
    }

    @Test func theCaseIsTheTanks() throws {
        // 50 cells along 1 m and 40 up 0.8 m, a metre thick; the liquid and the air as given, no surface tension, gravity down; the
        // step no longer than half a cell of a long wave's run, 0.5 · 0.02 / √(9.80665 · 0.5) = 4.516 ms; written a hundred times in the 4 s.
        let files = tank().caseFiles().files
        #expect(files["system/blockMeshDict"]?.contains("blocks (hex (0 1 2 3 4 5 6 7) (50 40 1) simpleGrading (1 1 1));") == true)
        #expect(files["system/blockMeshDict"]?.contains("(1 0.8 1)") == true)
        let transport = try #require(files["constant/transportProperties"])
        #expect(transport.contains("water { transportModel Newtonian; nu 1.0034e-06; rho 998.2; }") && transport.contains("air { transportModel Newtonian; nu 1.516e-05; rho 1.204; }"))
        #expect(transport.contains("sigma 0;") && files["constant/g"]?.contains("value (0 -9.80665 0);") == true)
        let control = try #require(files["system/controlDict"])
        #expect(control.contains("endTime 4;") && control.contains("writeInterval 0.04;") && control.contains("maxDeltaT 0.00451600755752;"), "\(control)")
        #expect(control.contains("forces { type forces; libs (forces); patches (walls); rho rho;"))
        // A column higher than the level sets the step.
        let high = tank(column: .init(width: 0.2, height: 0.7)).caseFiles().files["system/controlDict"]
        #expect(high?.contains(String(format: "maxDeltaT %.12g;", 0.5 * 0.02 / (9.80665 * 0.7).squareRoot())) == true)
    }

    @Test func aStandingWaveIsReadOffTheSurface() throws {
        // A surface 0.5 + 0.03 cos(πx/L) − 0.01 cos(3πx/L) over 40 cells: its first and third waves are 0.03 and −0.01 m, its second
        // none. A signal 2 + sin(2π t / 1.25) sampled every 0.05 s passes its mean upward every 1.25 s; one that never comes back has
        // no period.
        let surface = (0..<40).map { cell in
            let x = (Double(cell) + 0.5) / 40
            return 0.5 + 0.03 * cos(.pi * x) - 0.01 * cos(3 * .pi * x)
        }
        #expect(abs(FoamTank.mode(surface, number: 1) - 0.03) < 1e-12 && abs(FoamTank.mode(surface, number: 3) + 0.01) < 1e-12)
        #expect(abs(FoamTank.mode(surface, number: 2)) < 1e-12)
        let times = (0...120).map { Double($0) * 0.05 }
        let period = try #require(FoamTank.period(times: times, values: times.map { 2 + sin(2 * .pi * $0 / 1.25) }))
        #expect(abs(period - 1.25) < 1e-3, "\(period)")
        #expect(FoamTank.period(times: times, values: times.map { $0 * $0 }) == nil)
        // The linear theory: a tank 1 m long holding 0.5 m takes 2π / √(g π tanh(π/2)) = 1.182017 s for its first wave; deep, where
        // tanh is 1, 2π / √(g π); its third wave is shorter.
        #expect(abs(FoamTank.wavePeriod(number: 1, length: 1, depth: 0.5, gravity: 9.80665) - 1.182017) < 1e-6)
        #expect(abs(FoamTank.wavePeriod(number: 1, length: 1, depth: 50, gravity: 9.80665) - 2 * .pi / (9.80665 * .pi).squareRoot()) < 1e-12)
        #expect(FoamTank.wavePeriod(number: 3, length: 1, depth: 0.5, gravity: 9.80665) < 0.66)
    }

    @Test func theForceIsTheTablesFirstVector() {
        // OpenFOAM's table of forces, with brackets or without: the time and the x of the total force of each row.
        let table = """
            # Force
            # Time          total_x total_y total_z pressure_x pressure_y pressure_z viscous_x viscous_y viscous_z
            0.001           12.5 -4890 0 12.4 -4890 0 0.1 0 0
            0.002           (13.5 -4891 0) (13.4 -4891 0) (0.1 0 0)
            """
        #expect(FoamTank.forces(table) == [.init(time: 0.001, value: 12.5), .init(time: 0.002, value: 13.5)])
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func aBrakedTankSloshesAsTheLinearTheorySays() async throws {
        // Water 0.5 m deep in a tank 1 m long, braked at a fiftieth of g: the surface swings about the slope a/g. Its first wave
        // takes 1.182 s (within 0.5 %; the prototype was 0.05 % off) and swings about −4 L a / (π² g) = −8.106 mm, the slope's share
        // of it (within 1 %; 0.16 %); the walls are pushed forward, on average, by the water's mass times the braking, 499.1 kg ·
        // 0.196 m/s² = 97.89 N a metre of width (within 0.5 %; 0.05 %).
        let braking = 9.80665 / 50
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-tank-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let found = try await tank(.brake(braking)).solve(engine: FoamEngine(), in: directory, timeout: 600)
        let first = found.depths.map { FoamTank.mode($0, number: 1) }
        let period = try #require(FoamTank.period(times: found.times, values: first))
        #expect(abs(period / 1.182017 - 1) < 0.005, "\(period) s")
        // Whole swings only, so the mean is the middle of the swing.
        let swings = Int(4 / period), whole = found.times.lastIndex { $0 <= Double(swings) * period } ?? 0
        let middle = first[...whole].reduce(0, +) / Double(whole + 1)
        #expect(abs(middle / (-4 * braking / (.pi * .pi * 9.80665)) - 1) < 0.01, "\(middle) m")
        let pushes = found.force.filter { $0.time <= Double(swings) * period }
        let (start, end) = (try #require(pushes.first).time, try #require(pushes.last).time)
        let push = zip(pushes, pushes.dropFirst()).reduce(0) { $0 + ($1.0.value + $1.1.value) / 2 * ($1.1.time - $1.0.time) } / (end - start)
        #expect(abs(push / (998.2 * 0.5 * braking) - 1) < 0.005, "\(push) N/m")
    }
}
