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

/// Air flow around the shapes inside a wind-tunnel component: drag, lift and side force with their uncertainty,
/// for all bodies together and drag for each. Each shape node right under the tunnel is one body.
public struct TunnelSimulation: Simulation {
    public static let kind = "tunnel"
    public let version = "s2-shapes-1"

    public struct Outcome: Sendable {
        public let result: RunResult
        public let setup: TunnelSetup
        /// Velocity and density on every `stride`-th cell at the end of the run.
        public let field: FieldSnapshot
    }

    /// Bodies the lattice can tell apart besides the road.
    public static let maxBodies = Int(VoxelKernels.roadBody) - 1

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
        func number(_ key: ParamKey) -> Double {
            guard case .number(let value) = graph.value(of: target, key: key, registry: registry) else {
                preconditionFailure("the tunnel has no number \(key.raw)")
            }
            return value
        }
        guard case .choice(let roadID) = graph.value(of: target, key: "road", registry: registry),
            let road = RoadMode(rawValue: roadID)
        else { preconditionFailure("the tunnel has no road mode") }
        let speed = number("speed")
        let air = Air(temperature: number("temperature"), pressure: number("pressure"))

        let bodies = ShapeCompiler.shapes(under: target, in: graph)
        guard !bodies.isEmpty else { throw TunnelError.noBodies }
        guard bodies.count <= Self.maxBodies else { throw TunnelError.tooManyBodies(bodies.count) }
        let program = try ShapeCompiler.compile(graph, bodies: bodies, registry: registry)

        var budget = context.defaultBudget()
        let setup = try TunnelSizing.setup(
            body: program.bounds, speed: speed, kinematicViscosity: air.kinematicViscosity, soundSpeed: air.soundSpeed,
            cells: cells[fidelity] ?? TunnelSizing.defaultCells[fidelity]!, budget: budget, road: road)
        let grid = setup.grid
        let u = setup.units.uLattice
        let settings = FlowSettings(
            tau: setup.units.tau, collision: .trt, smagorinsky: 0.17, inflow: .uniform([u, 0, 0]),
            sponge: Swift.max(4, grid.nx / 12))
        let solver = try LBMSolver(context: context, grid: grid, storage: .fp16s, settings: settings, budget: &budget)
        try solver.setMotions(Self.motions(bodies: bodies, graph: graph, setup: setup))
        try Voxelizer(context: context, program: program).voxelize(solver, layout: setup.layout)
        solver.initialize()
        let shadows = Self.shadows(solver, bodies: bodies.count)

        let transient = Int(2 * Double(grid.nx) / u)
        let window = Int(Double(grid.nx) / u)
        let sampleEvery = Swift.max(1, window / 100)
        let total = transient + window
        var samples: [[SIMD3<Double>]] = []
        var series: [SIMD2<Double>] = []
        let scale = 1 / (0.5 * u * u * Double(shadows.all))
        while solver.timeStep < total {
            try Task.checkCancellation()
            solver.step(Swift.min(sampleEvery, total - solver.timeStep))
            let forces = solver.forces()
            let perBody = bodies.indices.map { forces[UInt8($0 + 1)]?.force ?? .zero }
            series.append([Double(solver.timeStep) * setup.units.dt, perBody.reduce(.zero, +).x * scale])
            if solver.timeStep > transient { samples.append(perBody) }
            progress(Double(solver.timeStep) / Double(total))
        }

        let newtons = { (lattice: Double) in setup.units.newtons(lattice, density: air.density) }
        func averaged(_ pick: ([SIMD3<Double>]) -> SIMD3<Double>) -> (mean: SIMD3<Double>, spread: SIMD3<Double>) {
            let values = samples.map(pick)
            let half = values.count / 2
            let early = values.prefix(half).reduce(.zero, +) / Double(Swift.max(half, 1))
            let late = values.suffix(values.count - half).reduce(.zero, +) / Double(Swift.max(values.count - half, 1))
            return (values.reduce(.zero, +) / Double(values.count), simd_abs(late - early))
        }
        let sum = averaged { $0.reduce(.zero, +) }
        var metrics: [String: Measured] = [
            "cd": Measured(sum.mean.x * scale, "1", uncertainty: sum.spread.x * scale),
            "cl": Measured(sum.mean.z * scale, "1", uncertainty: sum.spread.z * scale),
            "cs": Measured(sum.mean.y * scale, "1", uncertainty: sum.spread.y * scale),
            "drag": Measured(newtons(sum.mean.x), "N", uncertainty: newtons(sum.spread.x)),
            "lift": Measured(newtons(sum.mean.z), "N", uncertainty: newtons(sum.spread.z)),
            "frontalArea": Measured(Double(shadows.all) * setup.units.dx * setup.units.dx, "m2"),
            "reynolds": Measured(speed * program.bounds.size.x / air.kinematicViscosity, "1"),
            "cellSize": Measured(setup.units.dx, "m"),
            "cells": Measured(Double(grid.cells), "1"),
            "throughput": Measured(solver.throughput, "1"),
        ]
        for (index, id) in bodies.enumerated() {
            let body = averaged { $0[index] }
            metrics["drag:\(id.raw)"] = Measured(newtons(body.mean.x), "N", uncertainty: newtons(body.spread.x))
            metrics["frontalArea:\(id.raw)"] = Measured(Double(shadows.each[index]) * setup.units.dx * setup.units.dx, "m2")
        }
        let result = RunResult(kind: Self.kind, fidelity: fidelity, metrics: metrics, series: ["cd": series])
        let stride = Swift.max(1, Int(cbrt(Double(grid.cells) / 2_000_000).rounded(.up)))
        return Outcome(result: result, setup: setup, field: solver.snapshot(stride: stride))
    }

    /// The road moves with the air; on a moving road each wheel turns about its axle so its contact patch keeps
    /// pace with the road. Lattice units: velocities in cells per step, centres in cells.
    static func motions(bodies: [ComponentID], graph: ModelGraph, setup: TunnelSetup) -> [UInt8: BodyMotion] {
        guard setup.road == .moving else { return [:] }
        let registry = FlowKinds.registry
        let u = setup.units.uLattice
        var motions: [UInt8: BodyMotion] = [VoxelKernels.roadBody: BodyMotion(velocity: [u, 0, 0])]
        for (index, id) in bodies.enumerated() where graph.components[id]?.kind == "wheel" {
            let frame = ShapeFrame.parent(of: id, in: graph, registry: registry)
                .composed(with: ShapeFrame.local(of: id, in: graph, registry: registry))
            guard case .number(let radius) = graph.value(of: id, key: "radius", registry: registry) else { continue }
            let axle = simd_normalize(frame.rotation.columns.1)
            let cells = radius * frame.scale / setup.units.dx
            motions[UInt8(index + 1)] = BodyMotion(
                angularVelocity: -u / cells * axle, center: (frame.translation - setup.origin) / setup.units.dx)
        }
        return motions
    }

    /// Cells each body and all bodies together cover, seen along the flow.
    private static func shadows(_ solver: LBMSolver, bodies: Int) -> (each: [Int], all: Int) {
        let grid = solver.grid
        let types = solver.flags.contents().bindMemory(to: UInt8.self, capacity: grid.cells)
        let ids = solver.bodyIDs.contents().bindMemory(to: UInt8.self, capacity: grid.cells)
        var each = [Int](repeating: 0, count: bodies)
        var all = 0
        for z in 0..<grid.nz {
            for y in 0..<grid.ny {
                var seen = Set<UInt8>()
                for x in 0..<grid.nx {
                    let n = x + grid.nx * (y + grid.ny * z)
                    let id = ids[n]
                    if types[n] & 3 == CellType.solid.rawValue, id >= 1, Int(id) <= bodies { seen.insert(id) }
                }
                for id in seen { each[Int(id) - 1] += 1 }
                if !seen.isEmpty { all += 1 }
            }
        }
        return (each, all)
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
