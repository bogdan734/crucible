import Foundation
import Testing

@testable import CrucibleEngine

/// The gas in a pipe by finite volumes: against the exact Riemann solution, at rest, and as a sound wave.
@Suite struct EnginePipeTests {
    private let air = EngineGas(fresh: (gamma: 1.4, constant: 287), burnt: (gamma: 1.4, constant: 287))

    /// The flow in `pipe` advanced to `time` s, no gas let in or out at its ends.
    private func run(_ flow: EnginePipeFlow, to time: Double) -> EnginePipeFlow {
        var flow = flow, now = 0.0
        while now < time - 1e-15 {
            let dt = min(flow.maxStep(cfl: 0.8), time - now)
            flow.step(dt, left: nil, right: nil)
            now += dt
        }
        return flow
    }

    @Test func sodShockTubeIsWithinTwoPercent() {
        // Sod's tube in SI: 1 kg/m³ at 1 bar on the left of the middle, 0.125 kg/m³ at 0.1 bar on the right, a metre wide so that the
        // walls hardly touch it; at 0.2 √(ρ/p) s per metre the density along 400 cells is within 2 % of the exact one in L1, and at the
        // second order of the scheme within 1 % (0.35 % when it was written).
        let pipe = EnginePipe(length: 1, diameterIn: 1, diameterOut: 1, cells: 400, wallTemperature: 300)
        let start = EnginePipeFlow(pipe: pipe, gas: air) { x in x < 0.5 ? (1e5, 1e5 / 287, 0, 0) : (1e4, 1e4 / (0.125 * 287), 0, 0) }
        let time = 0.2 * (1.0 / 1e5).squareRoot()
        let flow = run(start, to: time)
        let exact = ExactRiemann(left: .init(density: 1, velocity: 0, pressure: 1e5), right: .init(density: 0.125, velocity: 0, pressure: 1e4), gamma: 1.4)
        var (error, size) = (0.0, 0.0)
        for cell in 0..<pipe.cells {
            let x = (Double(cell) + 0.5) / Double(pipe.cells)
            let wanted = exact.sample((x - 0.5) / time).density
            error += abs(flow.state(cell).density - wanted)
            size += wanted
        }
        #expect(error / size < 0.01, "L1 \(error / size)")
        // The pressure between the waves, 0.3031 bar in Toro's table 4.2 for these states.
        #expect(abs(exact.star.pressure / 1e5 - 0.30313) < 1e-4 && abs(flow.state(250).pressure / exact.star.pressure - 1) < 0.01, "\(flow.state(250).pressure)")
    }

    @Test func aStillTaperedPipeStaysStill() {
        // Air at rest in a pipe narrowing from 50 to 30 mm: the walls' push balances the pressure on the faces exactly, cell by cell.
        let pipe = EnginePipe(length: 0.5, diameterIn: 0.05, diameterOut: 0.03, cells: 50, wallTemperature: 300)
        var flow = EnginePipeFlow(pipe: pipe, gas: air) { _ in (1e5, 300, 0, 0) }
        for _ in 0..<1000 { flow.step(flow.maxStep(cfl: 0.8), left: nil, right: nil) }
        #expect((0..<pipe.cells).allSatisfy { abs(flow.state($0).velocity) < 1e-9 && abs(flow.state($0).pressure - 1e5) < 1e-6 }, "\(flow.state(25))")
    }

    @Test func aClosedEndSendsAPulseBackAsAPulse() {
        // A hump moving left from 0.3 m meets the closed start, doubles against it and comes back: after 0.6 m / c it is at 0.3 m again,
        // moving right, and still a rise of pressure.
        let pipe = EnginePipe(length: 1, diameterIn: 1, diameterOut: 1, cells: 500, wallTemperature: 300)
        let (c, density) = ((1.4 * 287 * 300.0).squareRoot(), 1e5 / (287 * 300.0))
        let start = EnginePipeFlow(pipe: pipe, gas: air) { x in
            let rise = 500 * exp(-pow((x - 0.3) / 0.02, 2))
            let pressure = 1e5 + rise, rho = density * pow(pressure / 1e5, 1 / 1.4)
            return (pressure, pressure / (287 * rho), -rise / (density * c), 0)
        }
        let flow = run(start, to: 0.6 / c)
        let crest = (0..<pipe.cells).max { flow.state($0).pressure < flow.state($1).pressure } ?? 0
        #expect(abs((Double(crest) + 0.5) / 500 - 0.3) < 3.0 / 500 && flow.state(crest).pressure > 1e5 + 300 && flow.state(crest).velocity > 0, "\(crest): \(flow.state(crest))")
    }

    @Test func theWallRubsAndWarmsTheFlow() {
        // Air at 30 m/s and 300 K along 20 mm with a wall at 400 K: Re 37 750, Blasius's f/2 · ρ|u| slows it by 0.0510 m/s and Colburn's
        // film of 125.8 W/(m²·K) warms it by 0.302 K in 0.1 ms, in the middle, where the closed ends' waves have not come.
        let pipe = EnginePipe(length: 1, diameterIn: 0.02, diameterOut: 0.02, cells: 100, wallTemperature: 400)
        let flow = run(EnginePipeFlow(pipe: pipe, gas: air) { _ in (1e5, 300, 30, 0) }, to: 1e-4)
        let middle = flow.state(50)
        #expect(abs((30 - middle.velocity) / 0.0510 - 1) < 0.05 && abs((middle.temperature - 300) / 0.302 - 1) < 0.05, "\(middle)")
    }

    @Test func aPulseTravelsAtTheSpeedOfSound() {
        // A small pressure hump moving right, at 300 K: after 1 ms its crest has gone c = √(1.4 · 287 · 300) = 347.2 mm.
        let pipe = EnginePipe(length: 1, diameterIn: 1, diameterOut: 1, cells: 500, wallTemperature: 300)
        let (c, density) = ((1.4 * 287 * 300.0).squareRoot(), 1e5 / (287 * 300.0))
        let start = EnginePipeFlow(pipe: pipe, gas: air) { x in
            let rise = 500 * exp(-pow((x - 0.2) / 0.02, 2))
            let pressure = 1e5 + rise, rho = density * pow(pressure / 1e5, 1 / 1.4)
            return (pressure, pressure / (287 * rho), rise / (density * c), 0)
        }
        let flow = run(start, to: 1e-3)
        let crest = (0..<pipe.cells).max { flow.state($0).pressure < flow.state($1).pressure } ?? 0
        #expect(abs((Double(crest) + 0.5) / 500 - (0.2 + c * 1e-3)) < 2.0 / 500, "crest at \(Double(crest) / 500) m")
    }
}

/// Fresh charge and burnt gas mixed in a pipe.
@Suite struct EngineGasTests {
    @Test func aMixtureTakesItsHeatsByMass() {
        // Half fresh (γ 1.4, R 287) and half burnt (γ 1.3, R 290): R 288.5, c_v 0.5 · 287/0.4 + 0.5 · 290/0.3 = 842.08, γ 1.342603.
        let gas = EngineGas(fresh: (gamma: 1.4, constant: 287), burnt: (gamma: 1.3, constant: 290))
        let half = gas.mixed(0.5)
        #expect(abs(half.constant - 288.5) < 1e-9 && abs(half.gamma - 1.342603) < 1e-6, "\(half)")
        #expect(gas.mixed(0) == (1.4, 287) && abs(gas.mixed(1).gamma - 1.3) < 1e-12 && gas.mixed(1).constant == 290)
    }
}
