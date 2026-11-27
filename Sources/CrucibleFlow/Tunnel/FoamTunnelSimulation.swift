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
/// A wind at an angle to the model turns the bodies in the tunnel (`TunnelWind`); a wind with a profile over the ground comes in by
/// OpenFOAM's atmospheric conditions, over the fixed floor, and is always solved with turbulence. The fans in the tunnel (`FanKinds`)
/// blow in it, each by its curve; the run tells the flow through each, the pressure it adds there and its thrust.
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
        let plan = try plan(graph, target: target)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-tunnel-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let started = Date()
        var metrics: [String: Measured] = [:]
        let found: FoamExternal.Result
        if plan.heated.isEmpty {
            found = try await FoamExternal(plan.setup).solve(engine: engine, in: directory, timeout: 24 * 3600, progress: progress)
        } else {
            let (conditions, fluid) = (plan.conditions, plan.fluid)
            let around = FoamHeatedBodies.Air(temperature: conditions.temperature, density: fluid.density, heatCapacity: fluid.heatCapacity, prandtl: fluid.prandtl)
            let solved = try await FoamHeatedBodies(plan.setup, bodies: plan.heated, air: around).solve(engine: engine, in: directory, timeout: 24 * 3600, progress: progress)
            found = solved.flow
            metrics = Self.heatMetrics(Array(solved.heat.values), power: plan.heated.map(\.power).reduce(0, +), air: conditions.temperature)
        }
        try Task.checkCancellation()
        metrics.merge(Self.metrics(found, plan: plan)) { ours, _ in ours }
        metrics["seconds"] = Measured(Date().timeIntervalSince(started), "s")
        return RunResult(kind: Self.kind, fidelity: fidelity, metrics: metrics, series: [:])
    }

    /// What a run solves, worked out before any of it is solved: the tunnel's conditions and medium, the Reynolds number by the
    /// bodies' length along the wind, their shadow, the case, and the bodies that give off heat, each a region of its own.
    struct Plan {
        let conditions: TunnelRig.Conditions
        let fluid: TunnelFluid
        let reynolds: Double
        let frontalArea: Double
        let setup: FoamExternal.Setup
        let heated: [FoamHeatedBodies.Body]
        /// The tunnel's fans as the model has them; the case names them fan0, fan1 and on in this order.
        let fans: [FanKinds.Fan]
    }

    func plan(_ graph: ModelGraph, target: ComponentID) throws -> Plan {
        guard graph.components[target]?.kind == "wind_tunnel" else { throw TunnelError.notATunnel(target) }
        let conditions = TunnelRig.conditions(graph, target), turn = conditions.windAngle
        if conditions.profile != nil, conditions.road != .fixed { throw TunnelError.profileNeedsGround }
        let fluid = try conditions.medium.fluid(temperature: conditions.temperature, pressure: conditions.pressure)
        let bodies = ShapeCompiler.shapes(under: target, in: graph)
        guard !bodies.isEmpty else { throw TunnelError.noBodies }
        let program = try ShapeCompiler.compile(graph, bodies: bodies, registry: FlowKinds.registry, turn: turn)
        if let missing = program.missingMeshes.first { throw TunnelError.missingMesh(missing) }
        let box = program.bounds, reynolds = conditions.speed * box.size.x / fluid.kinematicViscosity
        let heated = try Self.heated(bodies, in: graph)
        if conditions.profile != nil, !heated.isEmpty { throw TunnelError.profileWithHeat }
        let fans: [FanKinds.Fan]
        do { fans = try FanKinds.fans(under: target, in: graph) } catch { throw TunnelError.fan(error.description) }
        if !fans.isEmpty, conditions.speed == 0 { throw TunnelError.fanInStillAir }
        // The surface a little finer than snappyHexMesh's finest cells: S/64 laminar, S/320 turbulent.
        let cells = Self.laminar(reynolds: reynolds, wind: conditions.profile) ? 128 : 320
        let surface = try BodySurface.make(program: program, context: context, cells: cells)
        // A heated body is a surface and a region of its own; the others stay one surface of walls.
        let plain = bodies.filter { id in !heated.contains { $0.id == id } }
        let walls = heated.isEmpty ? surface.mesh.asciiSTL : plain.isEmpty ? "" : try stl(of: plain, in: graph, cells: cells, turn: turn)
        var setup = Self.setup(
            surface: walls, area: surface.frontalArea, bounds: box, speed: conditions.speed, viscosity: fluid.kinematicViscosity,
            road: conditions.road, reynolds: reynolds, wind: conditions.profile, processes: processes)
        setup.roadVelocity = TunnelWind.road(speed: conditions.speed, angle: turn)
        setup.density = fluid.density
        setup.fans = Self.seen(fans, turn: turn)
        Self.makeRoom(for: setup.fans, in: &setup)
        let parts = try heated.enumerated().map { index, body in
            FoamHeatedBodies.Body(
                name: "heated\(index)", surface: try stl(of: [body.id], in: graph, cells: cells, turn: turn), conductivity: body.conductivity, power: body.power)
        }
        return Plan(conditions: conditions, fluid: fluid, reynolds: reynolds, frontalArea: surface.frontalArea, setup: setup, heated: parts, fans: fans)
    }

    /// The fans as the tunnel sees them under a wind at `turn` to the model: turned back about the vertical with the bodies.
    static func seen(_ fans: [FanKinds.Fan], turn: Double) -> [FoamExternal.Fan] {
        let frame = ShapeFrame(rotation: ShapeFrame.rotation(rx: 0, ry: 0, rz: -turn), translation: .zero, scale: 1)
        return fans.enumerated().map { index, fan in
            FoamExternal.Fan(
                name: "fan\(index)", centre: frame.apply(fan.centre), direction: frame.rotation * fan.direction, radius: fan.radius, hub: fan.hub, depth: fan.depth,
                curve: fan.curve)
        }
    }

    /// Widens the tunnel's air to hold the fans: four diameters of each all round it, and no lower than the floor.
    static func makeRoom(for fans: [FoamExternal.Fan], in setup: inout FoamExternal.Setup) {
        for fan in fans {
            setup.low = simd_min(setup.low, fan.centre - 8 * fan.radius)
            setup.high = simd_max(setup.high, fan.centre + 8 * fan.radius)
        }
        if setup.floor != .none { setup.low.z = 0 }
        setup.air = setup.low + setup.cell / 2
    }

    /// The run's numbers from what the solver found: the coefficients, the forces at the stream's dynamic pressure on the bodies'
    /// shadow, along the wind and, under a wind at an angle, in the model's axes too; the mesh and the residuals.
    static func metrics(_ found: FoamExternal.Result, plan: Plan) -> [String: Measured] {
        let pressure = 0.5 * plan.fluid.density * plan.conditions.speed * plan.conditions.speed * plan.frontalArea
        let swing = found.dragSwing / 2
        let numbers: [String: Measured] = [
            "cd": Measured(found.drag, "1", uncertainty: swing), "cl": Measured(found.lift, "1"), "cs": Measured(found.side, "1"),
            "drag": Measured(found.drag * pressure, "N", uncertainty: swing * pressure), "lift": Measured(found.lift * pressure, "N"),
            "frontalArea": Measured(plan.frontalArea, "m2"), "reynolds": Measured(plan.reynolds, "1"),
            "cells": Measured(Double(found.cells), "1"), "residualP": Measured(found.residualP, "1"), "residualU": Measured(found.residualU, "1"),
        ]
        var fans: [String: Measured] = [:]
        for (index, fan) in plan.fans.enumerated() {
            guard let settled = found.fans["fan\(index)"] else { continue }
            fans["fanFlow:\(fan.id.raw)"] = Measured(settled.flow, "m3/s")
            fans["fanPressure:\(fan.id.raw)"] = Measured(settled.pressure, "Pa")
            fans["fanThrust:\(fan.id.raw)"] = Measured(settled.pressure * fan.area, "N")
        }
        return numbers.merging(TunnelWind.metrics(along: found.drag * pressure, across: found.side * pressure, angle: plan.conditions.windAngle)) { ours, _ in ours }
            .merging(fans) { ours, _ in ours }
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

    /// The surface of `bodies` alone as an ASCII STL, turned to the wind with the rest.
    private func stl(of bodies: [ComponentID], in graph: ModelGraph, cells: Int, turn: Double) throws -> String {
        try BodySurface.make(program: ShapeCompiler.compile(graph, bodies: bodies, registry: FlowKinds.registry, turn: turn), context: context, cells: cells).mesh.asciiSTL
    }

    /// The Reynolds number by the bodies' length below which the flow is solved laminar.
    static let laminarBelow = 1000.0

    /// Whether the flow is meshed and solved as a laminar one: below that Reynolds number, unless the wind has a profile over the
    /// ground, which carries its turbulence with it however slow.
    static func laminar(reynolds: Double, wind: WindProfile?) -> Bool { reynolds < laminarBelow && wind == nil }

    /// The air round bodies in `bounds` whose surface is the STL `surface` and whose shadow is `area`, S their largest size: 3 S
    /// ahead, 6 S behind, 2.5 S to the sides and up (and down without a floor), or farther where the shadow would block more than a
    /// hundredth of the section. Turbulent: cubes of S/10 halved five times on the surface and three times round the bodies and their
    /// wake, three layers, 2500 iterations; laminar (below Re 1000): cubes of S/4 halved four and two times, no layers, 600 iterations.
    static func setup(
        surface: String, area: Double, bounds: AABB, speed: Double, viscosity: Double, road: RoadMode, reynolds: Double, wind: WindProfile? = nil,
        processes: Int
    ) -> FoamExternal.Setup {
        let size = bounds.size, largest = size.max(), laminar = laminar(reynolds: reynolds, wind: wind)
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
        var setup = FoamExternal.Setup(
            surface: surface, speed: speed, viscosity: viscosity,
            flow: laminar ? .laminar : .turbulent(intensity: 0.002, viscosityRatio: 10), floor: floor, low: low, high: high,
            air: low + cell / 2, cell: cell, surfaceLevel: laminar ? 4 : 5, near: near, layers: laminar ? 0 : 3, area: area,
            length: size.x, iterations: laminar ? 600 : 2500, processes: processes)
        setup.wind = wind
        return setup
    }
}
