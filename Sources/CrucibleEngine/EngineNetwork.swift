import Foundation

/// Pipes and the volumes their ends open into, advanced together: each linked end's face is found from the gas in the end cell and
/// the volume, the pipes step with those faces, and each volume takes what crossed them.
public struct EngineNetwork: Sendable {
    public enum End: Sendable { case start, end }

    /// How an end opens into its volume: as wide as the pipe, or through a smaller opening, m² with its discharge counted.
    public enum Opening: Equatable, Sendable {
        case open
        case orifice(area: Double)
    }

    public struct Link: Sendable {
        public var pipe: Int
        public var end: End
        public var volume: Int
        public var opening: Opening

        public init(pipe: Int, end: End, volume: Int, opening: Opening) {
            (self.pipe, self.end, self.volume, self.opening) = (pipe, end, volume, opening)
        }
    }

    public var pipes: [EnginePipeFlow]
    public var volumes: [EngineVolume]
    public let links: [Link]

    public init(pipes: [EnginePipeFlow], volumes: [EngineVolume], links: [Link]) {
        self.pipes = pipes
        self.volumes = volumes
        self.links = links
    }

    /// The longest step, s, every pipe allows.
    public func maxStep(cfl: Double) -> Double { pipes.map { $0.maxStep(cfl: cfl) }.min() ?? .infinity }

    /// kg in the pipes and in every volume but the room.
    public var mass: Double { pipes.map(\.totalMass).reduce(0, +) + volumes.filter { !$0.fixed }.map(\.mass).reduce(0, +) }

    /// Advances everything by `dt` s, the faces in `given` set from outside (a cylinder's valves) at the ends they name.
    public mutating func advance(_ dt: Double, given: [(pipe: Int, end: End, face: EnginePipeFlow.Face)] = []) {
        var faces = pipes.map { _ in [EnginePipeFlow.Face?](repeating: nil, count: 2) }
        for (pipe, end, face) in given { faces[pipe][end == .start ? 0 : 1] = face }
        for link in links {
            let face = EngineBoundary.face(of: pipes[link.pipe], at: link.end, against: volumes[link.volume].outside, through: link.opening, step: dt)
            faces[link.pipe][link.end == .start ? 0 : 1] = face
            // A face's flows run along the pipe: into it at its start, out of it at its end.
            let gain = link.end == .start ? -dt : dt
            volumes[link.volume].receive(mass: gain * face.mass, energy: gain * face.energy, burnt: gain * face.burnt)
        }
        for index in pipes.indices { pipes[index].step(dt, left: faces[index][0], right: faces[index][1]) }
    }
}

/// The gas on the far side of a pipe's end: a volume, the room, or a cylinder; Pa, K, burnt share, and its γ and R, J/(kg·K).
struct EngineOutside {
    var pressure: Double
    var temperature: Double
    var burnt: Double
    var gamma: Double
    var constant: Double
}

extension EngineVolume {
    var outside: EngineOutside {
        let (gamma, constant) = mixture
        return EngineOutside(pressure: pressure, temperature: temperature, burnt: burnt, gamma: gamma, constant: constant)
    }
}

/// What crosses the face where a pipe ends against the gas outside it, each second, along the pipe.
enum EngineBoundary {
    static func face(
        of flow: EnginePipeFlow, at end: EngineNetwork.End, against outside: EngineOutside, through opening: EngineNetwork.Opening, step: Double
    ) -> EnginePipeFlow.Face {
        let cell = end == .start ? 0 : flow.pipe.cells - 1
        let area = flow.pipe.area(at: end == .start ? 0 : flow.pipe.length)
        // +1 where the pipe runs on from the face: at its start.
        let inward = end == .start ? 1.0 : -1.0
        let gas = flow.state(cell)
        switch opening {
        case .open:
            let state = open(gas, inward: inward, outside: outside)
            let flux = state.flux
            return EnginePipeFlow.Face(mass: flux[0] * area, momentum: flux[1] * area, energy: flux[2] * area, burnt: flux[3] * area)
        case .orifice(let opening):
            return orifice(gas, inward: inward, area: area, opening: opening, outside: outside, cellVolume: flow.volume(cell), step: step)
        }
    }

    /// m³/s through a pipe's end that is open to `outside`, along the pipe: the gas's speed in the opening times its area.
    static func volumeFlow(of flow: EnginePipeFlow, at end: EngineNetwork.End, against outside: EngineOutside) -> Double {
        let gas = flow.state(end == .start ? 0 : flow.pipe.cells - 1)
        return open(gas, inward: end == .start ? 1 : -1, outside: outside).velocity * flow.pipe.area(at: end == .start ? 0 : flow.pipe.length)
    }

    /// The gas at an end as wide as the pipe, as half a Riemann problem (Toro, chapter 4): on the pipe's side the face's speed into the
    /// pipe is the end cell's plus what a shock or a rarefaction running into the pipe adds, v* = v + f(p*), with the cell's own entropy;
    /// on the outside, gas flowing out leaves at the outside's pressure, and gas flowing in comes from the outside at rest along its
    /// isentrope, no faster than sound.
    private static func open(_ gas: EnginePipeFlow.State, inward: Double, outside: EngineOutside) -> EnginePipeFlow.State {
        let speed = inward * gas.velocity, gamma = gas.gamma
        /// Toro's f_K: the speed a wave from the face to pressure `p` adds on the pipe's side.
        func added(_ p: Double) -> Double {
            if p > gas.pressure {
                return (p - gas.pressure) * (2 / ((gamma + 1) * gas.density) / (p + (gamma - 1) / (gamma + 1) * gas.pressure)).squareRoot()
            }
            return 2 * gas.sound / (gamma - 1) * (pow(p / gas.pressure, (gamma - 1) / (2 * gamma)) - 1)
        }
        /// The pipe side's density at the face at pressure `p`: across the shock, or along the cell's isentrope.
        func density(_ p: Double) -> Double {
            guard p > gas.pressure else { return gas.density * pow(p / gas.pressure, 1 / gamma) }
            let ratio = (gamma - 1) / (gamma + 1)
            return gas.density * (p / gas.pressure + ratio) / (ratio * p / gas.pressure + 1)
        }
        let leaving = speed + added(outside.pressure)
        if leaving <= 0 {
            let faceDensity = density(outside.pressure), sound = (gamma * outside.pressure / faceDensity).squareRoot()
            // Faster than sound out of the pipe, the outside cannot reach in: the cell's own gas leaves.
            guard -leaving < sound else { return gas }
            return EnginePipeFlow.State(
                density: faceDensity, velocity: inward * leaving, pressure: outside.pressure, burnt: gas.burnt, gamma: gamma, constant: gas.constant)
        }
        let (outerGamma, constant) = (outside.gamma, outside.constant)
        let rest = (outerGamma * constant * outside.temperature).squareRoot(), exponent = (outerGamma - 1) / outerGamma
        /// The speed into the pipe of gas from the outside at rest expanded to `p`.
        func drawn(_ p: Double) -> Double { rest * max(0, 2 / (outerGamma - 1) * (1 - pow(p / outside.pressure, exponent))).squareRoot() }
        // Where both sides agree; the outside's gas reaches sound at its critical pressure, below which it can come no faster.
        let critical = outside.pressure * pow(2 / (outerGamma + 1), 1 / exponent)
        var face = critical
        if speed + added(critical) - drawn(critical) < 0 {
            var (low, high) = (critical, outside.pressure)
            for _ in 0..<60 {
                let middle = (low + high) / 2
                if speed + added(middle) - drawn(middle) < 0 { low = middle } else { high = middle }
            }
            face = (low + high) / 2
        }
        let temperature = outside.temperature * pow(face / outside.pressure, exponent)
        return EnginePipeFlow.State(
            density: face / (constant * temperature), velocity: inward * drawn(face), pressure: face, burnt: outside.burnt, gamma: outerGamma, constant: constant)
    }

    /// The flow through an opening smaller than the pipe, by the equation of a nozzle from the side of higher pressure, the pipe's at its
    /// stagnation; no more in one step than would bring the end cell to the outside's pressure, so that it settles instead of chattering.
    private static func orifice(
        _ gas: EnginePipeFlow.State, inward: Double, area: Double, opening: Double, outside: EngineOutside, cellVolume: Double, step: Double
    ) -> EnginePipeFlow.Face {
        let heat = gas.gamma * gas.constant / (gas.gamma - 1)
        let stagnation = gas.temperature + gas.velocity * gas.velocity / (2 * heat)
        let held = abs(outside.pressure - gas.pressure) * cellVolume / (gas.gamma * gas.constant * gas.temperature) / step
        let along: Double, energy: Double, burnt: Double
        if outside.pressure > gas.pressure {
            let (gamma, constant) = (outside.gamma, outside.constant)
            let flow = min(
                held,
                EngineValves.massFlow(
                    area: opening, upstreamPressure: outside.pressure, upstreamTemperature: outside.temperature, downstreamPressure: gas.pressure,
                    gasConstant: constant, gamma: gamma))
            along = inward * flow
            energy = gamma * constant / (gamma - 1) * outside.temperature
            burnt = outside.burnt
        } else {
            let pressure = gas.pressure * pow(stagnation / gas.temperature, gas.gamma / (gas.gamma - 1))
            let flow = min(
                held,
                EngineValves.massFlow(
                    area: opening, upstreamPressure: pressure, upstreamTemperature: stagnation, downstreamPressure: outside.pressure,
                    gasConstant: gas.constant, gamma: gas.gamma))
            along = -inward * flow
            energy = heat * stagnation
            burnt = gas.burnt
        }
        return EnginePipeFlow.Face(
            mass: along, momentum: along * along / (gas.density * area) + gas.pressure * area, energy: along * energy, burnt: along * burnt)
    }
}
