import CrucibleCore
import CrucibleGPU
import CrucibleGeometry
import Foundation
import simd

public enum TunnelError: Error, Equatable, Sendable {
    case notATunnel(ComponentID)
    case noBodies
    case tooManyBodies(Int)
    /// The mesh file of this node is not loaded: the body would be empty.
    case missingMesh(ComponentID)
    /// This body gives off heat but has no conductivity to carry it to its surface.
    case heatedWithoutConductivity(ComponentID)
    /// The tunnel's medium has its numbers as a liquid only between these temperatures, K: colder it freezes, hotter it boils.
    case notLiquid(medium: String, from: Double, to: Double)
    /// A wind that grows with the height blows over ground that stands still: the tunnel needs its fixed floor.
    case profileNeedsGround
    /// Such a wind is solved by the reference run alone; the lattice has the same stream at every height.
    case profileNeedsReference
    /// And not yet round bodies that give off heat.
    case profileWithHeat
    /// A fan whose numbers make no fan, with the reason.
    case fan(String)
    /// A fan in air that stands still: the reference run needs a stream to carry what the fan blows out of its box of air.
    case fanInStillAir
}

/// The flow of the tunnel's medium, air or a liquid, around the shapes inside a wind-tunnel component: drag, lift and side force with
/// their uncertainty, for all bodies together and drag for each. Each shape node right under the tunnel is one body.
public struct TunnelSimulation: Simulation {
    public static let kind = "tunnel"
    public let version = "s7-wall-2"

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
    private let gpuShare: Double

    /// `gpuShare` is the part of the GPU the run may take: below 1 it rests between stretches of stepping (the flow
    /// and its numbers stay the same, the run takes longer), and the rest of the Mac does not stutter.
    public init(context: GPUContext, cells: [Fidelity: Int] = TunnelSizing.defaultCells, gpuShare: Double = 1) {
        self.context = context
        self.cells = cells
        self.gpuShare = gpuShare
    }

    public func run(
        _ graph: ModelGraph, target: ComponentID, fidelity: Fidelity, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> RunResult {
        try await outcome(graph, target: target, fidelity: fidelity, progress: progress).result
    }

    /// The run with its final field. `frames`, when given, gets the flow about two times a second while it develops.
    public func outcome(
        _ graph: ModelGraph, target: ComponentID, fidelity: Fidelity, progress: @escaping @Sendable (Double) -> Void,
        frames: (@Sendable (TunnelFrame) -> Void)? = nil, frameInterval: Double = 0.5
    ) async throws -> Outcome {
        let rig = try TunnelRig(
            context: context, graph: graph, tunnel: target, cells: cells[fidelity] ?? TunnelSizing.defaultCells[fidelity]!)
        let setup = rig.setup
        let solver = rig.solver
        let grid = setup.grid
        let u = setup.units.uLattice
        let transient = Int(2 * Double(grid.nx) / u)
        let window = Int(Double(grid.nx) / u)
        let sampleEvery = Swift.max(1, window / 100)
        let total = transient + window
        var samples: [[SIMD3<Double>]] = []
        var series: [SIMD2<Double>] = []
        let scale = rig.coefficientScale
        var lastFrame = Date()
        while solver.timeStep < total {
            try Task.checkCancellation()
            let started = Date()
            solver.step(Swift.min(sampleEvery, total - solver.timeStep))
            let perBody = rig.forces()
            series.append([Double(solver.timeStep) * setup.units.dt, perBody.reduce(.zero, +).x * scale])
            if solver.timeStep > transient { samples.append(perBody) }
            let done = Double(solver.timeStep) / Double(total)
            progress(done)
            if let frames, Date().timeIntervalSince(lastFrame) >= frameInterval {
                lastFrame = Date()
                frames(rig.frame(series: series, progress: done))
            }
            if gpuShare < 1 {
                try await Task.sleep(for: .seconds(GPUPacing.rest(afterBusy: Date().timeIntervalSince(started), share: gpuShare)))
            }
        }

        let fluid = rig.fluid
        let newtons = { (lattice: Double) in setup.units.newtons(lattice, density: fluid.density) }
        func averaged(_ pick: ([SIMD3<Double>]) -> SIMD3<Double>) -> (mean: SIMD3<Double>, spread: SIMD3<Double>) {
            let values = samples.map(pick)
            let half = values.count / 2
            let early = values.prefix(half).reduce(.zero, +) / Double(Swift.max(half, 1))
            let late = values.suffix(values.count - half).reduce(.zero, +) / Double(Swift.max(values.count - half, 1))
            return (values.reduce(.zero, +) / Double(values.count), simd_abs(late - early))
        }
        let sum = averaged { $0.reduce(.zero, +) }
        let area = setup.units.dx * setup.units.dx
        let span = try ShapeCompiler.compile(graph, bodies: rig.bodies, registry: FlowKinds.registry, turn: rig.conditions.windAngle).bounds.size.x
        var metrics: [String: Measured] = [
            "cd": Measured(sum.mean.x * scale, "1", uncertainty: sum.spread.x * scale),
            "cl": Measured(sum.mean.z * scale, "1", uncertainty: sum.spread.z * scale),
            "cs": Measured(sum.mean.y * scale, "1", uncertainty: sum.spread.y * scale),
            "drag": Measured(newtons(sum.mean.x), "N", uncertainty: newtons(sum.spread.x)),
            "lift": Measured(newtons(sum.mean.z), "N", uncertainty: newtons(sum.spread.z)),
            "frontalArea": Measured(Double(rig.shadows.all) * area, "m2"),
            "reynolds": Measured(rig.conditions.speed * span / fluid.kinematicViscosity, "1"),
            "cellSize": Measured(setup.units.dx, "m"),
            "cells": Measured(Double(grid.cells), "1"),
            "throughput": Measured(solver.throughput, "1"),
        ]
        metrics.merge(TunnelWind.metrics(along: newtons(sum.mean.x), across: newtons(sum.mean.y), angle: rig.conditions.windAngle)) { ours, _ in ours }
        // The lattice does not blow: the fans in the tunnel are the reference run's, and the run says how many it left out.
        let fans = graph.components.values.filter { $0.parent == target && $0.kind == FanKinds.fan.kind }.count
        if fans > 0 { metrics["fansLeftOut"] = Measured(Double(fans), "1") }
        for (index, id) in rig.bodies.enumerated() {
            let body = averaged { $0[index] }
            metrics["drag:\(id.raw)"] = Measured(newtons(body.mean.x), "N", uncertainty: newtons(body.spread.x))
            metrics["frontalArea:\(id.raw)"] = Measured(Double(rig.shadows.each[index]) * area, "m2")
        }
        let result = RunResult(kind: Self.kind, fidelity: fidelity, metrics: metrics, series: ["cd": series])
        return Outcome(result: result, setup: setup, field: rig.frame(series: series, progress: 1).field)
    }

    /// The road moves with the air, or under a wind at an angle along the model with the part of the wind that is along it
    /// (`TunnelWind.road`); on a moving road each wheel turns about its axle so its contact patch keeps pace with the road. Lattice
    /// units: velocities in cells per step, centres in cells, both in the tunnel's frame.
    static func motions(bodies: [ComponentID], graph: ModelGraph, setup: TunnelSetup, spinWheels: Bool) -> [UInt8: BodyMotion] {
        guard setup.road == .moving else { return [:] }
        let registry = FlowKinds.registry
        let road = TunnelWind.road(speed: setup.units.uLattice, angle: setup.turn)
        var motions: [UInt8: BodyMotion] = [VoxelKernels.roadBody: BodyMotion(velocity: road)]
        guard spinWheels else { return motions }
        let seen = ShapeFrame(rotation: ShapeFrame.rotation(rx: 0, ry: 0, rz: -setup.turn), translation: .zero, scale: 1)
        for (index, id) in bodies.enumerated() where graph.components[id]?.kind == "wheel" {
            let frame = seen.composed(with: ShapeFrame.parent(of: id, in: graph, registry: registry))
                .composed(with: ShapeFrame.local(of: id, in: graph, registry: registry))
            guard case .number(let radius) = graph.value(of: id, key: "radius", registry: registry) else { continue }
            let axle = simd_normalize(frame.rotation.columns.1)
            let cells = radius * frame.scale / setup.units.dx
            motions[UInt8(index + 1)] = BodyMotion(
                angularVelocity: -simd_length(road) / cells * axle, center: (frame.translation - setup.origin) / setup.units.dx)
        }
        return motions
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
    /// W/(m K), by Sutherland's law (White, table 1-3: 0.0241 at 273 K, S 194 K): 0.0262 at 300 K, where Incropera's table A.4 has 0.0263.
    var conductivity: Double { 0.0241 * pow(temperature / 273, 1.5) * (273 + 194) / (temperature + 194) }
    /// J/(kg K) at constant pressure: Incropera's table A.4 at 300 K; it moves by a few parts in a thousand from 250 to 350 K.
    static let heatCapacity = 1007.0
    var prandtl: Double { dynamicViscosity * Self.heatCapacity / conductivity }
    var soundSpeed: Double { (1.4 * Self.gasConstant * temperature).squareRoot() }
}
