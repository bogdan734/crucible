import CrucibleCore
import CrucibleGPU
import CrucibleGeometry
import Foundation
import simd

public enum TunnelError: Error, Equatable, Sendable {
    case notATunnel(ComponentID)
    case noBodies
    case tooManyBodies(Int)
}

/// Air flow around the bodies inside a wind-tunnel component: drag, lift and side force with their uncertainty.
public struct TunnelSimulation: Simulation {
    public static let kind = "tunnel"
    public let version = "s1-lbm-1"

    public struct Outcome: Sendable {
        public let result: RunResult
        public let setup: TunnelSetup
        /// Velocity and density on every `stride`-th cell at the end of the run.
        public let field: FieldSnapshot
    }

    private let context: GPUContext
    private let cells: [Fidelity: Int]

    public init(context: GPUContext, cells: [Fidelity: Int] = TunnelSizing.defaultCells) {
        self.context = context
        self.cells = cells
    }

    public func run(
        _ graph: ModelGraph, target: ComponentID, fidelity: Fidelity, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> RunResult {
        try await outcome(graph, target: target, fidelity: fidelity, progress: progress).result
    }

    public func outcome(
        _ graph: ModelGraph, target: ComponentID, fidelity: Fidelity, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> Outcome {
        let registry = FlowKinds.registry
        guard graph.components[target]?.kind == "wind_tunnel" else { throw TunnelError.notATunnel(target) }
        func number(_ id: ComponentID, _ key: ParamKey) -> Double {
            guard case .number(let value) = graph.value(of: id, key: key, registry: registry) else { return .nan }
            return value
        }
        let speed = number(target, "speed")
        let air = Air(temperature: number(target, "temperature"), pressure: number(target, "pressure"))

        let bodies = graph.components.values.filter { $0.kind == "primitive" && isInside($0.id, target, graph) }
            .sorted { $0.id < $1.id }
            .map { body -> BodyShape in
                let shape: String
                if case .choice(let id) = graph.value(of: body.id, key: "shape", registry: registry) { shape = id } else { shape = "box" }
                return BodyShape(
                    shape: shape, center: [number(body.id, "x"), number(body.id, "y"), number(body.id, "z")],
                    half: [number(body.id, "sizeX"), number(body.id, "sizeY"), number(body.id, "sizeZ")] / 2)
            }
        guard !bodies.isEmpty else { throw TunnelError.noBodies }
        guard bodies.count <= Self.groundBody - 1 else { throw TunnelError.tooManyBodies(bodies.count) }
        let bounds = bodies.dropFirst().reduce(bodies[0].bounds) { $0.union($1.bounds) }

        var budget = context.defaultBudget()
        let setup = try TunnelSizing.setup(
            body: bounds, speed: speed, kinematicViscosity: air.kinematicViscosity, soundSpeed: air.soundSpeed,
            cells: cells[fidelity] ?? TunnelSizing.defaultCells[fidelity]!, budget: budget)
        let grid = setup.grid
        let u = setup.units.uLattice
        let settings = FlowSettings(
            tau: setup.units.tau, collision: .trt, smagorinsky: 0.17, inflow: .uniform([u, 0, 0]),
            sponge: Swift.max(4, grid.nx / 12))
        let solver = try LBMSolver(context: context, grid: grid, storage: .fp16s, settings: settings, budget: &budget)

        var shadow = Set<Int>()
        let road = UInt8(Self.groundBody)
        try solver.setCells(motions: setup.ground ? [road: BodyMotion(velocity: [u, 0, 0])] : [:]) { cell in
            if cell.x == 0 { return (.inflow, 0) }
            if cell.x == grid.nx - 1 { return (.outflow, 0) }
            if setup.ground, cell.z == 0 || cell.z == grid.nz - 1 { return (.solid, road) }
            let position = setup.position(cell)
            for (index, body) in bodies.enumerated() where body.contains(position) {
                shadow.insert(cell.y + grid.ny * cell.z)
                return (.solid, UInt8(index + 1))
            }
            return (.fluid, 0)
        }
        solver.initialize()

        let transient = Int(2 * Double(grid.nx) / u)
        let window = Int(Double(grid.nx) / u)
        let sampleEvery = Swift.max(1, window / 100)
        let total = transient + window
        var samples: [SIMD3<Double>] = []
        var series: [SIMD2<Double>] = []
        let area = Double(shadow.count)
        let scale = 1 / (0.5 * u * u * area)
        while solver.timeStep < total {
            try Task.checkCancellation()
            solver.step(Swift.min(sampleEvery, total - solver.timeStep))
            var force = SIMD3<Double>.zero
            for (id, value) in solver.forces() where id != road { force += value.force }
            series.append([Double(solver.timeStep) * setup.units.dt, force.x * scale])
            if solver.timeStep > transient { samples.append(force) }
            progress(Double(solver.timeStep) / Double(total))
        }

        let mean = samples.reduce(.zero, +) / Double(samples.count)
        let half = samples.count / 2
        let early = samples.prefix(half).reduce(.zero, +) / Double(Swift.max(half, 1))
        let late = samples.suffix(samples.count - half).reduce(.zero, +) / Double(Swift.max(samples.count - half, 1))
        let spread = simd_abs(late - early)
        let newtons = { (lattice: Double) in setup.units.newtons(lattice, density: air.density) }
        let metrics: [String: Measured] = [
            "cd": Measured(mean.x * scale, "1", uncertainty: spread.x * scale),
            "cl": Measured(mean.z * scale, "1", uncertainty: spread.z * scale),
            "cs": Measured(mean.y * scale, "1", uncertainty: spread.y * scale),
            "drag": Measured(newtons(mean.x), "N", uncertainty: newtons(spread.x)),
            "lift": Measured(newtons(mean.z), "N", uncertainty: newtons(spread.z)),
            "frontalArea": Measured(area * setup.units.dx * setup.units.dx, "m2"),
            "reynolds": Measured(speed * bounds.size.x / air.kinematicViscosity, "1"),
            "cellSize": Measured(setup.units.dx, "m"),
            "cells": Measured(Double(grid.cells), "1"),
            "throughput": Measured(solver.throughput, "1"),
        ]
        let result = RunResult(kind: Self.kind, fidelity: fidelity, metrics: metrics, series: ["cd": series])
        let stride = Swift.max(1, Int(cbrt(Double(grid.cells) / 2_000_000).rounded(.up)))
        return Outcome(result: result, setup: setup, field: solver.snapshot(stride: stride))
    }

    /// Floor and ceiling of a tunnel with a ground: a road that moves with the air.
    static let groundBody = 15

    private func isInside(_ id: ComponentID, _ tunnel: ComponentID, _ graph: ModelGraph) -> Bool {
        var current = graph.components[id]?.parent
        while let parent = current {
            if parent == tunnel { return true }
            current = graph.components[parent]?.parent
        }
        return false
    }
}

/// Air as an ideal gas with Sutherland's viscosity (White, Viscous Fluid Flow).
struct Air {
    let temperature: Double
    let pressure: Double

    static let gasConstant = 287.05

    var density: Double { pressure / (Self.gasConstant * temperature) }
    var dynamicViscosity: Double { 1.716e-5 * pow(temperature / 273.15, 1.5) * (273.15 + 110.4) / (temperature + 110.4) }
    var kinematicViscosity: Double { dynamicViscosity / density }
    var soundSpeed: Double { (1.4 * Self.gasConstant * temperature).squareRoot() }
}

/// A primitive body as the wind tunnel sees it; S2 replaces this with SDF shapes.
struct BodyShape: Sendable {
    let shape: String
    let center: SIMD3<Double>
    let half: SIMD3<Double>

    var bounds: AABB { AABB(min: center - half, max: center + half) }

    func contains(_ p: SIMD3<Double>) -> Bool {
        let q = (p - center) / half
        switch shape {
        case "sphere": return simd_length_squared(q) <= 1
        case "cylinder": return q.x * q.x + q.y * q.y <= 1 && abs(q.z) <= 1
        default: return abs(q.x) <= 1 && abs(q.y) <= 1 && abs(q.z) <= 1
        }
    }
}
