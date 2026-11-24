import CrucibleCore
import CrucibleGPU
import CrucibleGeometry
import Foundation
import simd

/// The wind tunnel's reference runs, on OpenFOAM: the bodies' surface (`BodySurface`) in a box of the tunnel's medium, air or a
/// liquid, with its speed and floor, meshed by snappyHexMesh and solved by simpleFoam (`FoamExternal`), laminar below Re 1000 and with Menter's
/// k-ω SST above. The numbers are the lattice runs' and, besides, the mesh's cells, the residuals the solver ended with and the
/// seconds it took. A body that gives off heat is a region of its own, solved with the air by chtMultiRegionSimpleFoam
/// (`FoamHeatedBodies`); the run then tells the heat that left the bodies, the hottest point and the bodies' thermal resistance.
public struct FoamTunnelSimulation: Simulation {
    public static let kind = TunnelSimulation.kind
    public let version = "openfoam-1"

    private let context: GPUContext
    private let engine: FoamEngine
    private let processes: Int

    public init(context: GPUContext, engine: FoamEngine = FoamEngine(), processes: Int = Swift.max(1, ProcessInfo.processInfo.activeProcessorCount - 2)) {
        (self.context, self.engine, self.processes) = (context, engine, processes)
    }

    public func run(
        _ graph: ModelGraph, target: ComponentID, fidelity: Fidelity, progress: @escaping @Sendable (Double) -> Void
    ) async throws -> RunResult {
        guard graph.components[target]?.kind == "wind_tunnel" else { throw TunnelError.notATunnel(target) }
        let conditions = TunnelRig.conditions(graph, target)
        let fluid = try conditions.medium.fluid(temperature: conditions.temperature, pressure: conditions.pressure)
        let bodies = ShapeCompiler.shapes(under: target, in: graph)
        guard !bodies.isEmpty else { throw TunnelError.noBodies }
        let program = try ShapeCompiler.compile(graph, bodies: bodies, registry: FlowKinds.registry)
        if let missing = program.missingMeshes.first { throw TunnelError.missingMesh(missing) }
        let box = program.bounds, length = box.size.x
        let reynolds = conditions.speed * length / fluid.kinematicViscosity
        let heated = try Self.heated(bodies, in: graph)
        // The surface a little finer than snappyHexMesh's finest cells: S/64 laminar, S/320 turbulent.
        let cells = reynolds < Self.laminarBelow ? 128 : 320
        let surface = try BodySurface.make(program: program, context: context, cells: cells)
        // A heated body is a surface and a region of its own; the others stay one surface of walls.
        let plain = bodies.filter { id in !heated.contains { $0.id == id } }
        let walls = heated.isEmpty ? surface.mesh.asciiSTL : plain.isEmpty ? "" : try stl(of: plain, in: graph, cells: cells)
        let setup = Self.setup(
            surface: walls, area: surface.frontalArea, bounds: box, speed: conditions.speed, viscosity: fluid.kinematicViscosity,
            road: conditions.road, reynolds: reynolds, processes: processes)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-tunnel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let started = Date()
        var metrics: [String: Measured] = [:]
        let found: FoamExternal.Result
        if heated.isEmpty {
            found = try await FoamExternal(setup).solve(engine: engine, in: directory, timeout: 24 * 3600, progress: progress)
        } else {
            let parts = try heated.enumerated().map { index, body in
                FoamHeatedBodies.Body(
                    name: "heated\(index)", surface: try stl(of: [body.id], in: graph, cells: cells), conductivity: body.conductivity, power: body.power)
            }
            let around = FoamHeatedBodies.Air(temperature: conditions.temperature, density: fluid.density, heatCapacity: fluid.heatCapacity, prandtl: fluid.prandtl)
            let solved = try await FoamHeatedBodies(setup, bodies: parts, air: around).solve(engine: engine, in: directory, timeout: 24 * 3600, progress: progress)
            found = solved.flow
            metrics = Self.heatMetrics(Array(solved.heat.values), power: heated.map(\.power).reduce(0, +), air: conditions.temperature)
        }
        try Task.checkCancellation()
        let pressure = 0.5 * fluid.density * conditions.speed * conditions.speed * surface.frontalArea
        let swing = found.dragSwing / 2
        metrics.merge([
            "cd": Measured(found.drag, "1", uncertainty: swing), "cl": Measured(found.lift, "1"), "cs": Measured(found.side, "1"),
            "drag": Measured(found.drag * pressure, "N", uncertainty: swing * pressure), "lift": Measured(found.lift * pressure, "N"),
            "frontalArea": Measured(surface.frontalArea, "m2"), "reynolds": Measured(reynolds, "1"),
            "cells": Measured(Double(found.cells), "1"), "residualP": Measured(found.residualP, "1"),
            "residualU": Measured(found.residualU, "1"), "seconds": Measured(Date().timeIntervalSince(started), "s"),
        ]) { ours, _ in ours }
        return RunResult(kind: Self.kind, fidelity: fidelity, metrics: metrics, series: [:])
    }

    /// The heated bodies' numbers together: the heat that left them for the air, W; the hottest point of any, shown in °C; and the
    /// thermal resistance between that point and the air for all their power, K/W.
    static func heatMetrics(_ heat: [FoamHeatedBodies.Heat], power: Double, air: Double) -> [String: Measured] {
        let hottest = heat.map(\.hottest).max() ?? air
        return [
            "heat": Measured(heat.map(\.toAir).reduce(0, +), "W"), "hottest": Measured(hottest, "degC"),
            "thermalResistance": Measured((hottest - air) / power, "K/W"),
        ]
    }

    /// The bodies that give off heat, with their power in W and conductivity in W/(m K); a heated one without a conductivity is
    /// refused.
    static func heated(_ bodies: [ComponentID], in graph: ModelGraph) throws -> [(id: ComponentID, power: Double, conductivity: Double)] {
        try bodies.compactMap { id in
            guard case .number(let power) = graph.value(of: id, key: "heat", registry: FlowKinds.registry), power > 0 else { return nil }
            guard case .number(let conductivity) = graph.value(of: id, key: "conductivity", registry: FlowKinds.registry), conductivity > 0 else {
                throw TunnelError.heatedWithoutConductivity(id)
            }
            return (id, power, conductivity)
        }
    }

    /// The surface of `bodies` alone as an ASCII STL.
    private func stl(of bodies: [ComponentID], in graph: ModelGraph, cells: Int) throws -> String {
        try BodySurface.make(program: ShapeCompiler.compile(graph, bodies: bodies, registry: FlowKinds.registry), context: context, cells: cells).mesh.asciiSTL
    }

    /// The Reynolds number by the bodies' length below which the flow is solved laminar.
    static let laminarBelow = 1000.0

    /// The air round bodies in `bounds` whose surface is the STL `surface` and whose shadow is `area`, S their largest size: 3 S
    /// ahead, 6 S behind, 2.5 S to the sides and up (and down without a floor), or farther where the shadow would block more than a
    /// hundredth of the section. Turbulent: cubes of S/10 halved five times on the surface and three times round the bodies and their
    /// wake, three layers, 2500 iterations; laminar (below Re 1000): cubes of S/4 halved four and two times, no layers, 600 iterations.
    static func setup(
        surface: String, area: Double, bounds: AABB, speed: Double, viscosity: Double, road: RoadMode, reynolds: Double, processes: Int
    ) -> FoamExternal.Setup {
        let size = bounds.size, largest = size.max(), laminar = reynolds < laminarBelow
        let floor: FoamExternal.Floor = road == .moving ? .moving : road == .fixed ? .fixed : .none
        // The walls slip, and air squeezed past bodies that block much of the tunnel drags them harder: the Ahmed body, blocking 2.5 %,
        // dragged 2.5 % more than at 0.9 %. The side d where (width + 2d)(height + 2d), or (width + 2d)(top + d) over a floor, is 100 times
        // the shadow.
        let blocking = floor == .none
            ? (((size.y - size.z) * (size.y - size.z) + 400 * area).squareRoot() - size.y - size.z) / 4
            : (((size.y - 2 * bounds.max.z) * (size.y - 2 * bounds.max.z) + 800 * area).squareRoot() - size.y - 2 * bounds.max.z) / 4
        let side = max(2.5 * largest, blocking)
        let low = SIMD3(bounds.min.x - 3 * largest, bounds.min.y - side, floor == .none ? bounds.min.z - side : 0)
        let high = SIMD3(bounds.max.x + 6 * largest, bounds.max.y + side, bounds.max.z + side)
        let cell = largest / (laminar ? 4 : 10)
        let near = (
            low: SIMD3(bounds.min.x - 0.2 * largest, bounds.min.y - 0.2 * largest, floor == .none ? bounds.min.z - 0.2 * largest : 0),
            high: SIMD3(bounds.max.x + 1.5 * size.x, bounds.max.y + 0.2 * largest, bounds.max.z + 0.2 * largest), level: laminar ? 2 : 3)
        return FoamExternal.Setup(
            surface: surface, speed: speed, viscosity: viscosity,
            flow: laminar ? .laminar : .turbulent(intensity: 0.002, viscosityRatio: 10), floor: floor, low: low, high: high,
            air: low + cell / 2, cell: cell, surfaceLevel: laminar ? 4 : 5, near: near, layers: laminar ? 0 : 3, area: area,
            length: size.x, iterations: laminar ? 600 : 2500, processes: processes)
    }
}
