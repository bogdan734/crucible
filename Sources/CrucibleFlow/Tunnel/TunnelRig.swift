import CrucibleCore
import CrucibleGPU
import CrucibleGeometry
import Foundation
import simd

/// The flow while a run goes on: what the window draws two times a second.
public struct TunnelFrame: Sendable {
    public let setup: TunnelSetup
    public let field: FieldSnapshot
    /// Cd of all bodies against time so far, seconds.
    public let series: [SIMD2<Double>]
    /// 0 to 1 for a run; nil for the live tunnel, which never ends.
    public let progress: Double?
}

/// A tunnel ready to step for one model: its domain, solver and bodies. A run builds one and steps it to the end;
/// the live tunnel keeps one and reshapes it in place while the body still fits the domain.
final class TunnelRig: @unchecked Sendable {
    struct Conditions: Equatable {
        let speed: Double
        let medium: TunnelMedium
        let temperature: Double
        let pressure: Double
        let road: RoadMode
        let spinWheels: Bool
        /// rad between the wind and the model's x; and the wind's profile over the ground, nil for the same stream at every height.
        let windAngle: Double
        let profile: WindProfile?
    }

    let setup: TunnelSetup
    let solver: LBMSolver
    let conditions: Conditions
    let fluid: TunnelFluid
    private let context: GPUContext
    /// The body box the domain was sized for.
    private let sizedFor: AABB
    private(set) var bodies: [ComponentID]
    private(set) var shadows: (each: [Int], all: Int)

    init(context: GPUContext, graph: ModelGraph, tunnel: ComponentID, cells: Int) throws {
        guard graph.components[tunnel]?.kind == "wind_tunnel" else { throw TunnelError.notATunnel(tunnel) }
        conditions = Self.conditions(graph, tunnel)
        guard conditions.profile == nil else { throw conditions.road == .fixed ? TunnelError.profileNeedsReference : TunnelError.profileNeedsGround }
        fluid = try conditions.medium.fluid(temperature: conditions.temperature, pressure: conditions.pressure)
        let (bodies, program) = try Self.shapes(graph, tunnel, turn: conditions.windAngle)
        var budget = context.defaultBudget()
        var sized = try TunnelSizing.setup(
            body: program.bounds, speed: conditions.speed, kinematicViscosity: fluid.kinematicViscosity, soundSpeed: fluid.soundSpeed,
            cells: cells, budget: budget, road: conditions.road)
        sized.turn = conditions.windAngle
        setup = sized
        let grid = setup.grid
        // Regularized, not TRT: with the magic parameter fixed, TRT's second rate goes to zero as tau nears 1/2 and
        // the antisymmetric modes stop relaxing (the Ahmed body at 35° turned to NaN); SRT keeps a grid-scale density
        // checkerboard there, which the regularized collision damps threefold every step. The wall model, since the
        // first cell sits hundreds of wall units out: without it the boundary layer of the Ahmed body lived as at
        // Re 3000 and came off right behind the nose.
        let settings = FlowSettings(
            tau: setup.units.tau, collision: .regularized, smagorinsky: 0.17, inflow: .uniform([setup.units.uLattice, 0, 0]),
            sponge: Swift.max(4, grid.nx / 12), wallModel: true)
        solver = try LBMSolver(context: context, grid: grid, storage: .fp16s, settings: settings, budget: &budget)
        self.context = context
        self.bodies = bodies
        sizedFor = program.bounds
        shadows = ([], 0)
        try solver.setMotions(TunnelSimulation.motions(bodies: bodies, graph: graph, setup: setup, spinWheels: conditions.spinWheels))
        try Voxelizer(context: context, program: program).voxelize(solver, layout: setup.layout)
        solver.initialize()
        shadows = Self.shadows(solver, bodies: bodies.count)
    }

    /// New shapes in the same domain: cells and walls change, the flow goes on. False when the medium or the road
    /// changed, or the bodies grew out of the room the domain was sized for; then a new rig is needed.
    func reshape(_ graph: ModelGraph, tunnel: ComponentID) throws -> Bool {
        guard Self.conditions(graph, tunnel) == conditions else { return false }
        let (bodies, program) = try Self.shapes(graph, tunnel, turn: conditions.windAngle)
        let room = sizedFor.expanded(by: 0.25 * simd_length(sizedFor.size))
        guard room.contains(program.bounds.min), room.contains(program.bounds.max) else { return false }
        self.bodies = bodies
        try solver.setMotions(TunnelSimulation.motions(bodies: bodies, graph: graph, setup: setup, spinWheels: conditions.spinWheels))
        try Voxelizer(context: context, program: program).voxelize(solver, layout: setup.layout)
        shadows = Self.shadows(solver, bodies: bodies.count)
        return true
    }

    /// Force on each body, lattice units, averaged over this step and one more: near tau = 1/2 the non-equilibrium
    /// part of the populations flips sign every step, and one step alone over- or undershoots.
    func forces() -> [SIMD3<Double>] {
        let first = solver.forces()
        solver.step(1)
        let second = solver.forces()
        return bodies.indices.map { index in
            let id = UInt8(index + 1)
            return ((first[id]?.force ?? .zero) + (second[id]?.force ?? .zero)) / 2
        }
    }

    /// Lattice force → force coefficient on the frontal area of all bodies.
    var coefficientScale: Double {
        let u = setup.units.uLattice
        return 1 / (0.5 * u * u * Double(Swift.max(shadows.all, 1)))
    }

    /// Every `stride`-th cell, with about two million points at most.
    func frame(series: [SIMD2<Double>], progress: Double?) -> TunnelFrame {
        let stride = Swift.max(1, Int(cbrt(Double(setup.grid.cells) / 2_000_000).rounded(.up)))
        return TunnelFrame(setup: setup, field: solver.snapshot(stride: stride), series: series, progress: progress)
    }

    static func conditions(_ graph: ModelGraph, _ tunnel: ComponentID) -> Conditions {
        let registry = FlowKinds.registry
        func number(_ key: ParamKey) -> Double {
            guard case .number(let value) = graph.value(of: tunnel, key: key, registry: registry) else {
                preconditionFailure("the tunnel has no number \(key.raw)")
            }
            return value
        }
        guard case .choice(let roadID) = graph.value(of: tunnel, key: "road", registry: registry),
            let road = RoadMode(rawValue: roadID),
            case .flag(let spin) = graph.value(of: tunnel, key: "spinWheels", registry: registry),
            case .choice(let mediumID) = graph.value(of: tunnel, key: "medium", registry: registry), let medium = TunnelMedium(id: mediumID),
            case .choice(let profile) = graph.value(of: tunnel, key: "windProfile", registry: registry)
        else { preconditionFailure("the tunnel has no road mode, medium or wind profile") }
        return Conditions(
            speed: number("speed"), medium: medium, temperature: number("temperature"), pressure: number("pressure"), road: road, spinWheels: spin,
            windAngle: number("windAngle"),
            profile: profile == "log" ? WindProfile(speed: number("speed"), height: number("windHeight"), roughness: number("roughness")) : nil)
    }

    private static func shapes(_ graph: ModelGraph, _ tunnel: ComponentID, turn: Double) throws -> ([ComponentID], ShapeProgram) {
        let bodies = ShapeCompiler.shapes(under: tunnel, in: graph)
        guard !bodies.isEmpty else { throw TunnelError.noBodies }
        guard bodies.count <= TunnelSimulation.maxBodies else { throw TunnelError.tooManyBodies(bodies.count) }
        let program = try ShapeCompiler.compile(graph, bodies: bodies, registry: FlowKinds.registry, turn: turn)
        if let missing = program.missingMeshes.first { throw TunnelError.missingMesh(missing) }
        return (bodies, program)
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
