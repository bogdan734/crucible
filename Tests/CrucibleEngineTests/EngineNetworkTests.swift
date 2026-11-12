import Foundation
import Testing

@testable import CrucibleEngine

/// Pipes joined to volumes and to the room: a resonator, a choked throttle, and a closed network that keeps its gas.
@Suite struct EngineNetworkTests {
    private let air = EngineGas(fresh: (gamma: 1.4, constant: 287), burnt: (gamma: 1.4, constant: 287))

    private func still(_ pipe: EnginePipe, pressure: Double = 1e5) -> EnginePipeFlow {
        EnginePipeFlow(pipe: pipe, gas: air) { _ in (pressure, 300, 0, 0) }
    }

    @Test func aHelmholtzResonatorRingsAtItsFrequency() {
        // A pipe 0.3 m by 30 mm open to the room at its start and into a litre at its end, the litre 1 % above the room: the litre's
        // pressure rings at the root of kL tan kL = AL/V, kL = 0.44484, 81.93 Hz (the lumped formula says 84.82), within 3 %.
        let pipe = EnginePipe(length: 0.3, diameterIn: 0.03, diameterOut: 0.03, cells: 60, wallTemperature: 300)
        var network = EngineNetwork(
            pipes: [still(pipe)], volumes: [.room(pressure: 1e5, temperature: 300, gas: air), EngineVolume(volume: 1e-3, pressure: 1.01e5, temperature: 300, gas: air)],
            links: [.init(pipe: 0, end: .start, volume: 0, opening: .open), .init(pipe: 0, end: .end, volume: 1, opening: .open)])
        var (time, crossings, last) = (0.0, [Double](), network.volumes[1].pressure - 1e5)
        while time < 0.06 {
            let dt = network.maxStep(cfl: 0.8)
            network.advance(dt)
            time += dt
            let now = network.volumes[1].pressure - 1e5
            if last > 0 && now <= 0 { crossings.append(time - dt * now / (now - last)) }
            last = now
        }
        #expect(crossings.count >= 3, "\(crossings)")
        let period = (crossings[crossings.count - 1] - crossings[0]) / Double(crossings.count - 1)
        #expect(abs(1 / period / 81.93 - 1) < 0.03, "\(1 / period) Hz")
    }

    @Test func aSmallOpeningChokes() {
        // A large vessel at 2 bar and 300 K behind an opening of 1 cm² into a pipe that ends in the room: the opening chokes, and the
        // pipe carries A p₀ / √(R T₀) √(γ (2/(γ+1))^((γ+1)/(γ−1))) = 0.04667 kg/s once it has settled.
        let pipe = EnginePipe(length: 0.5, diameterIn: 0.03, diameterOut: 0.03, cells: 50, wallTemperature: 300)
        var network = EngineNetwork(
            pipes: [still(pipe)], volumes: [EngineVolume(volume: 1000, pressure: 2e5, temperature: 300, gas: air), .room(pressure: 1e5, temperature: 300, gas: air)],
            links: [.init(pipe: 0, end: .start, volume: 0, opening: .orifice(area: 1e-4)), .init(pipe: 0, end: .end, volume: 1, opening: .open)])
        var time = 0.0
        while time < 0.03 {
            let dt = network.maxStep(cfl: 0.8)
            network.advance(dt)
            time += dt
        }
        let middle = network.pipes[0].state(25)
        let flow = middle.density * middle.velocity * pipe.area(at: 0.25)
        #expect(abs(flow / 0.04667 - 1) < 0.02, "\(flow) kg/s")
    }

    @Test func aClosedNetworkKeepsItsMass() {
        // Two volumes at different pressures joined by a pipe through an opening at one end and openly at the other: the gas sloshes
        // between them, and its mass stays what it was to 1e-9.
        let pipe = EnginePipe(length: 0.4, diameterIn: 0.03, diameterOut: 0.02, cells: 40, wallTemperature: 350)
        var network = EngineNetwork(
            pipes: [still(pipe)], volumes: [EngineVolume(volume: 2e-3, pressure: 1.5e5, temperature: 300, gas: air), EngineVolume(volume: 1e-3, pressure: 1e5, temperature: 300, gas: air)],
            links: [.init(pipe: 0, end: .start, volume: 0, opening: .orifice(area: 2e-4)), .init(pipe: 0, end: .end, volume: 1, opening: .open)])
        let before = network.mass
        for _ in 0..<2000 { network.advance(network.maxStep(cfl: 0.8)) }
        #expect(abs(network.mass / before - 1) < 1e-9, "\(network.mass) against \(before)")
        #expect(abs(network.volumes[0].pressure - network.volumes[1].pressure) < 0.4e5, "the gas moved")
        // Left for half a second, it settles: the opening's flow eases as the pressures meet instead of chattering across it.
        var time = 0.0
        while time < 0.5 {
            let dt = network.maxStep(cfl: 0.8)
            network.advance(dt)
            time += dt
        }
        let ends = (network.pipes[0].state(0).pressure, network.volumes[0].pressure, network.volumes[1].pressure)
        #expect(abs(ends.0 - ends.1) < 100 && abs(ends.1 - ends.2) < 100, "\(ends)")
    }
}

/// The face where a pipe ends against a volume, by hand: half a Riemann problem at an open end, a nozzle at an opening.
@Suite struct EngineBoundaryTests {
    private let air = EngineGas(fresh: (gamma: 1.4, constant: 287), burnt: (gamma: 1.4, constant: 287))
    private let room = EngineVolume.room(pressure: 1e5, temperature: 300, gas: EngineGas(fresh: (gamma: 1.4, constant: 287), burnt: (gamma: 1.4, constant: 287)))

    private func pipe(pressure: Double, velocity: Double = 0) -> EnginePipeFlow {
        EnginePipeFlow(pipe: EnginePipe(length: 1, diameterIn: 0.05, diameterOut: 0.05, cells: 10, wallTemperature: 300), gas: air) { _ in
            (pressure, 300, velocity, 0)
        }
    }

    private let area = Double.pi / 4 * 0.05 * 0.05

    @Test func gasFlowingOutLeavesAtTheOutsidesPressure() {
        // 1.2 bar at rest against the room at the pipe's end: a rarefaction takes the face to 1 bar and 44.63 m/s out, 1.2235 kg/m³.
        let face = EngineBoundary.face(of: pipe(pressure: 1.2e5), at: .end, against: room.outside, through: .open, step: 1e-5)
        #expect(abs(face.mass / area - 1.223545 * 44.6305) < 1e-3, "\(face.mass / area)")
        #expect(abs(face.momentum / area - (1.223545 * 44.6305 * 44.6305 + 1e5)) < 1, "\(face.momentum / area)")
    }

    @Test func gasFlowingInComesAlongTheOutsidesIsentrope() {
        // The room into 0.8 bar at the pipe's start: a shock runs into the pipe, and the face settles at 0.98427 bar, 52.20 m/s in,
        // 298.64 K, 1.14836 kg/m³; the energy it carries is the room's whole enthalpy, c_p 300 K a kilogram.
        let face = EngineBoundary.face(of: pipe(pressure: 0.8e5), at: .start, against: room.outside, through: .open, step: 1e-5)
        #expect(abs(face.mass / area - 1.148358 * 52.1996) < 1e-3, "\(face.mass / area)")
        #expect(abs(face.energy / face.mass - 1004.5 * 300) < 1, "\(face.energy / face.mass)")
        // Gas at 0.2 bar already rushing in at 200 m/s draws the room's gas in at sound: 0.52828 bar and 316.94 m/s at the face.
        let choked = EngineBoundary.face(of: pipe(pressure: 0.2e5, velocity: 200), at: .start, against: room.outside, through: .open, step: 1e-5)
        let sonic = 52_828.18 / (287 * 300 * pow(52_828.18 / 1e5, 0.4 / 1.4))
        #expect(abs(choked.mass / area - sonic * 316.938) < 0.05, "\(choked.mass / area) against \(sonic * 316.938)")
    }

    @Test func gasThroughAnOpeningCarriesTheWholeEnthalpyOfItsSide() {
        // In from the room through a square centimetre: c_p T₀ = 1004.5 · 300 J for each kilogram; out of the pipe the same at its own.
        let inward = EngineBoundary.face(of: pipe(pressure: 0.9e5), at: .start, against: room.outside, through: .orifice(area: 1e-4), step: 1e-5)
        #expect(inward.mass > 0 && abs(inward.energy / inward.mass - 301_350) < 1, "\(inward.energy / inward.mass)")
        let outward = EngineBoundary.face(of: pipe(pressure: 1.1e5), at: .end, against: room.outside, through: .orifice(area: 1e-4), step: 1e-5)
        #expect(outward.mass > 0 && abs(outward.energy / outward.mass - 301_350) < 1, "\(outward.energy / outward.mass)")
    }
}
