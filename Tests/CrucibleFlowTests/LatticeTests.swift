import Foundation
import simd
import Testing

@testable import CrucibleFlow

@Suite struct RefsTests {
    static let directory = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Validation/refs")

    @Test func allRefsHaveSourceAndDate() throws {
        let files = try FileManager.default.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
        #expect(files.count >= 4)
        for file in files {
            let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
            #expect(((object["source"] as? String) ?? "").count > 20, "\(file.lastPathComponent) names its source")
            #expect(((object["kind"] as? String) ?? "").isEmpty == false, "\(file.lastPathComponent) says primary or copy")
            let accessed = (object["accessed"] as? String) ?? ""
            #expect(accessed.range(of: #"^\d{4}-\d{2}-\d{2}$"#, options: .regularExpression) != nil)
        }
    }
}

@Suite struct LatticeTests {
    @Test func weightsSumToOne() {
        #expect(abs(D3Q19.w.reduce(0, +) - 1) < 1e-15)
    }

    @Test func oppositeIsInvolution() {
        for i in 0..<19 {
            #expect(D3Q19.opposite[D3Q19.opposite[i]] == i)
            #expect(D3Q19.c[D3Q19.opposite[i]] == 0 &- D3Q19.c[i])
        }
    }

    @Test func equilibriumMoments() {
        let rho = 1.02
        let u = SIMD3<Double>(0.03, -0.02, 0.01)
        let f = D3Q19.equilibrium(rho: rho, u: u)
        var momentum = SIMD3<Double>.zero
        var xx = 0.0
        var xy = 0.0
        for i in 0..<19 {
            let c = SIMD3<Double>(D3Q19.c[i])
            momentum += f[i] * c
            xx += f[i] * c.x * c.x
            xy += f[i] * c.x * c.y
        }
        #expect(abs(f.reduce(0, +) - rho) < 1e-12)
        #expect(simd_length(momentum - rho * u) < 1e-12)
        #expect(abs(xx - rho * (1.0 / 3.0 + u.x * u.x)) < 1e-12)
        #expect(abs(xy - rho * u.x * u.y) < 1e-12)
    }

    @Test func airCarNeedsLES() {
        let units = LatticeUnits(dx: 0.02, uLattice: 0.05, uPhys: 30, nuPhys: 1.5e-5)
        #expect(units.tau > 0.5 && units.tau - 0.5 < 1e-5)
        #expect(abs(units.reynolds(length: 4.5) / 9e6 - 1) < 1e-9)
        #expect(abs(units.dt - 0.05 * 0.02 / 30) < 1e-15)
    }
}

@Suite struct ReferenceLBMTests {
    private func totalMass(_ lbm: ReferenceLBM) -> Double {
        var total = 0.0
        for z in 0..<lbm.nz { for y in 0..<lbm.ny { for x in 0..<lbm.nx { total += lbm.density([x, y, z]) } } }
        return total
    }

    @Test func massConservedPeriodic() {
        var lbm = ReferenceLBM(nx: 6, ny: 6, nz: 6, tau: 0.7, collision: .trt) { p in
            let s = SIMD3<Double>(p) * (2 * Double.pi / 6)
            return (1 + 0.01 * sin(s.x) * cos(s.y), [0.02 * cos(s.z), 0.01 * sin(s.x), -0.015 * sin(s.y + s.z)])
        }
        let before = totalMass(lbm)
        for _ in 0..<300 { lbm.step() }
        #expect(abs(totalMass(lbm) / before - 1) < 1e-12)
    }

    /// Channel of 16 fluid cells between two walls, driven by a body force; TRT puts the walls exactly half-way.
    private func channel(force: Double) -> ReferenceLBM {
        let ny = 18
        let solid = (0..<ny).map { $0 == 0 || $0 == ny - 1 }
        return ReferenceLBM(nx: 1, ny: ny, nz: 1, tau: 1.0, collision: .trt, force: [force, 0, 0], solid: solid)
    }

    @Test func poiseuilleMatchesAnalytic() {
        let force = 1e-6
        var lbm = channel(force: force)
        for _ in 0..<2_500 { lbm.step() }
        let nu = (lbm.tau - 0.5) / 3
        var error = 0.0
        var norm = 0.0
        for y in 1...16 {
            let exact = force / (2 * nu) * (Double(y) - 0.5) * (16.5 - Double(y))
            let simulated = lbm.velocity([0, y, 0]).x
            error += (simulated - exact) * (simulated - exact)
            norm += exact * exact
        }
        #expect((error / norm).squareRoot() < 0.01)
    }

    @Test func wallForceBalancesBodyForce() {
        let force = 1e-6
        var lbm = channel(force: force)
        for _ in 0..<2_500 { lbm.step() }
        #expect(abs(lbm.wallForce().x / (force * 16) - 1) < 1e-3)
    }
}
