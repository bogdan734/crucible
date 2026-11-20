import Foundation
import CrucibleCore
import CrucibleGPU
import CrucibleGeometry
import Testing
import simd

@testable import CrucibleFlow

@Suite(.serialized) struct TunnelTests {
    private let budget = GPUBudget(capBytes: 17_000_000_000)

    @Test func carSizedBodyOnTheGround() throws {
        let car = AABB(min: [0, -0.9, 0], max: [4.5, 0.9, 1.5])
        let setup = try TunnelSizing.setup(
            body: car, speed: 30, kinematicViscosity: 1.5e-5, soundSpeed: 340, cells: 30_000_000, budget: budget, road: .moving)
        let dx = setup.units.dx
        #expect(setup.road == .moving && abs(setup.origin.z + dx / 2) < 1e-12)
        #expect(1.8 * 1.5 / (Double(setup.grid.ny * setup.grid.nz) * dx * dx) <= TunnelSizing.maxBlockage)
        #expect(car.min.x - setup.origin.x >= 3 * 1.8 - 1e-9)
        #expect(setup.origin.x + Double(setup.grid.nx - 1) * dx - car.max.x >= 6 * 1.8 - dx)
        #expect(abs(Double(setup.grid.cells) / 30e6 - 1) < 0.05)
        #expect(abs(setup.units.uLattice - 30 / 340 / 3.0.squareRoot()) < 1e-12)
    }

    /// The chat tells a model how big a cell is before any run: the same number the run will use.
    @Test func cellSizeIsTheCellOfTheSetup() throws {
        let car = AABB(min: [0, -0.9, 0], max: [4.5, 0.9, 1.5])
        for road in RoadMode.allCases {
            let setup = try TunnelSizing.setup(
                body: car, speed: 30, kinematicViscosity: 1.5e-5, soundSpeed: 340, cells: 4_000_000, budget: budget, road: road)
            #expect(setup.units.dx == TunnelSizing.cellSize(body: car, cells: 4_000_000, road: road), "\(road)")
        }
        #expect(TunnelSizing.cellSize(body: car, cells: 4_000_000, road: .moving) > TunnelSizing.cellSize(body: car, cells: 30_000_000, road: .moving))
    }

    @Test func overBudgetThrows() {
        let sphere = AABB(min: [-0.5, -0.5, 1], max: [0.5, 0.5, 2])
        #expect(throws: BudgetError.self) {
            _ = try TunnelSizing.setup(
                body: sphere, speed: 30, kinematicViscosity: 1.5e-5, soundSpeed: 340, cells: 4_000_000,
                budget: GPUBudget(capBytes: 1_000_000), road: .none)
        }
    }

    @Test func airAtSeaLevel() {
        let air = Air(temperature: 288.15, pressure: 101_325)
        #expect(abs(air.density / 1.225 - 1) < 0.001)
        #expect(abs(air.kinematicViscosity / 1.461e-5 - 1) < 0.02)
        #expect(abs(air.soundSpeed - 340.3) < 0.3)
    }

    @Test func airCarriesHeatAsTheTableSays() {
        // Incropera's table A.4 at 300 K: conductivity 0.0263 W/(m K), heat capacity 1007 J/(kg K), Prandtl number 0.707.
        let air = Air(temperature: 300, pressure: 101_325)
        #expect(abs(air.conductivity / 0.0263 - 1) < 0.005, "\(air.conductivity)")
        #expect(abs(air.prandtl / 0.707 - 1) < 0.005, "\(air.prandtl)")
    }

    @Test func starterSphereGivesFiniteDrag() async throws {
        let simulation = TunnelSimulation(context: try GPUContext(), cells: [.look: 150_000])
        let outcome = try await simulation.outcome(FlowKinds.starterGraph(), target: "tunnel", fidelity: .look) { _ in }
        let cd = try #require(outcome.result.metrics["cd"])
        #expect(cd.value.isFinite && cd.value > 0.05 && cd.value < 2, "cD \(cd.value)")
        #expect(cd.uncertainty != nil)
        #expect(outcome.result.series["cd"]?.isEmpty == false)
        #expect((outcome.result.metrics["frontalArea"]?.value ?? 0) > 0.5)
        #expect(outcome.field.rho.contains { $0 > 0 })
    }

    /// Resting between stretches of stepping changes how long a run takes and nothing else: the same steps give the same
    /// numbers.
    @Test func pacedRunGivesTheSameDrag() async throws {
        func drag(_ share: Double) async throws -> Double {
            let simulation = TunnelSimulation(context: try GPUContext(), cells: [.look: 100_000], gpuShare: share)
            let outcome = try await simulation.outcome(FlowKinds.starterGraph(), target: "tunnel", fidelity: .look) { _ in }
            return try #require(outcome.result.metrics["cd"]).value
        }
        let (full, paced) = (try await drag(1), try await drag(0.5))
        #expect(abs(full - paced) <= 1e-9 * abs(full), "cd \(full) at full speed, \(paced) paced")
    }

    /// A box and a cylinder side by side in a tunnel.
    private func pair(road: String) throws -> ModelGraph {
        var graph = ModelGraph()
        let commands: [Command] = [
            .add(Component(id: "tunnel", kind: "wind_tunnel", name: "T", values: ["road": .choice(road)])),
            .add(Component(id: "block", kind: "box", name: "B", parent: "tunnel", values: ["y": .number(-0.6), "z": .number(0.6)])),
            .add(Component(id: "post", kind: "cylinder", name: "C", parent: "tunnel", values: ["y": .number(0.6), "z": .number(0.6)])),
        ]
        for command in commands { graph = try graph.applying(command, registry: FlowKinds.registry).graph }
        return graph
    }

    @Test func shapeGraphRunsAndBodyForcesSumToTotal() async throws {
        let simulation = TunnelSimulation(context: try GPUContext(), cells: [.look: 200_000])
        let result = try await simulation.outcome(try pair(road: "moving"), target: "tunnel", fidelity: .look) { _ in }.result
        let total = try #require(result.metrics["drag"]?.value)
        let block = try #require(result.metrics["drag:block"]?.value)
        let post = try #require(result.metrics["drag:post"]?.value)
        #expect(total > 0 && block > 0 && post > 0)
        #expect(abs(block + post - total) <= 1e-9 * abs(total))
        let areas = (result.metrics["frontalArea:block"]?.value ?? 0) + (result.metrics["frontalArea:post"]?.value ?? 0)
        #expect(abs(areas - (result.metrics["frontalArea"]?.value ?? 0)) < 1e-9)
    }

    @Test func fixedRoadSlowsTheAirNearTheFloor() async throws {
        let simulation = TunnelSimulation(context: try GPUContext(), cells: [.look: 200_000])
        func floorSpeed(_ road: String) async throws -> Float {
            let outcome = try await simulation.outcome(try pair(road: road), target: "tunnel", fidelity: .look) { _ in }
            let field = outcome.field
            let g = field.grid
            let row = (0..<g.nx).map { field.u[field.index($0, g.ny / 2, 1)].x }
            return row[g.nx / 8]
        }
        let moving = try await floorSpeed("moving")
        let fixed = try await floorSpeed("fixed")
        // The fixed floor takes friction, but this close to the inlet its layer is thinner than the first cell: by
        // the wall model that cell keeps almost all of the stream (0.986 of it over the moving road on 05.11).
        #expect(fixed < 0.995 * moving, "fixed floor \(fixed), moving road \(moving)")
    }

    @Test func wheelsSpinWithMovingRoad() throws {
        var graph = FlowKinds.starterGraph()
        let preset = try #require(ShapePresets.all.first { $0.id == "sedan" })
        graph = try graph.applying(preset.make("tunnel", graph).command, registry: FlowKinds.registry).graph
        let bodies = ShapeCompiler.shapes(under: "tunnel", in: graph)
        let program = try ShapeCompiler.compile(graph, bodies: bodies, registry: FlowKinds.registry)
        let setup = try TunnelSizing.setup(
            body: program.bounds, speed: 30, kinematicViscosity: 1.5e-5, soundSpeed: 340, cells: 1_000_000, budget: budget,
            road: .moving)
        let motions = TunnelSimulation.motions(bodies: bodies, graph: graph, setup: setup, spinWheels: true)
        let u = setup.units.uLattice
        let radiusCells = 0.32 / setup.units.dx
        let wheelMotions = bodies.indices.filter { graph.components[bodies[$0]]?.kind == "wheel" }.compactMap { motions[UInt8($0 + 1)] }
        #expect(wheelMotions.count == 4)
        for motion in wheelMotions {
            #expect(abs(motion.angularVelocity.y + u / radiusCells) < 1e-12, "turns so the contact patch moves with the road")
            // The bottom of the wheel moves at the road's speed.
            #expect(abs(simd_cross(motion.angularVelocity, [0, 0, -radiusCells]).x - u) < 1e-12)
        }
        #expect(motions[15]?.velocity == [u, 0, 0])
        let fixed = try TunnelSizing.setup(
            body: program.bounds, speed: 30, kinematicViscosity: 1.5e-5, soundSpeed: 340, cells: 1_000_000, budget: budget, road: .fixed)
        #expect(TunnelSimulation.motions(bodies: bodies, graph: graph, setup: fixed, spinWheels: true).isEmpty)
        #expect(TunnelSimulation.motions(bodies: bodies, graph: graph, setup: setup, spinWheels: false).keys.sorted() == [15])
    }

    @Test func tooManyBodiesThrow() async throws {
        var graph = try pair(road: "none")
        for k in 0..<TunnelSimulation.maxBodies {
            let ball = Component(id: ComponentID("ball\(k)"), kind: "sphere", name: "b", parent: "tunnel", values: ["x": .number(Double(3 * k))])
            graph = try graph.applying(.add(ball), registry: FlowKinds.registry).graph
        }
        let simulation = TunnelSimulation(context: try GPUContext(), cells: [.look: 10_000])
        await #expect(throws: TunnelError.tooManyBodies(TunnelSimulation.maxBodies + 2)) {
            _ = try await simulation.run(graph, target: "tunnel", fidelity: .look) { _ in }
        }
    }

    @Test func runStreamsFrames() async throws {
        final class Frames: @unchecked Sendable {
            private let lock = NSLock()
            private var frames: [TunnelFrame] = []
            func add(_ frame: TunnelFrame) { lock.withLock { frames.append(frame) } }
            var all: [TunnelFrame] { lock.withLock { frames } }
        }
        let frames = Frames()
        let simulation = TunnelSimulation(context: try GPUContext(), cells: [.look: 150_000])
        let outcome = try await simulation.outcome(
            FlowKinds.starterGraph(), target: "tunnel", fidelity: .look, progress: { _ in }, frames: frames.add, frameInterval: 0)
        let seen = frames.all
        #expect(seen.count > 10)
        #expect(zip(seen, seen.dropFirst()).allSatisfy { ($0.progress ?? 0) < ($1.progress ?? 0) })
        #expect(seen.allSatisfy { $0.field.grid == outcome.field.grid })
        #expect(seen.last?.series.count == outcome.result.series["cd"]?.count)
    }

    @Test func onlyTunnelsCanBeRun() async throws {
        let simulation = TunnelSimulation(context: try GPUContext(), cells: [.look: 10_000])
        await #expect(throws: TunnelError.notATunnel("body1")) {
            _ = try await simulation.run(FlowKinds.starterGraph(), target: "body1", fidelity: .look) { _ in }
        }
    }
}

@Suite struct RunServiceTests {
    private actor Counter {
        var runs = 0
        func hit() { runs += 1 }
    }

    private struct Fake: Simulation {
        static let kind = "fake"
        let version = "1"
        let counter: Counter

        func run(
            _ graph: ModelGraph, target: ComponentID, fidelity: Fidelity, progress: @escaping @Sendable (Double) -> Void
        ) async throws -> RunResult {
            await counter.hit()
            return RunResult(kind: Self.kind, fidelity: fidelity, metrics: [:], series: [:])
        }
    }

    @Test func cachesBySameModelAndRerunsAfterAChange() async throws {
        let service = RunService()
        let counter = Counter()
        let fake = Fake(counter: counter)
        var graph = FlowKinds.starterGraph()
        _ = try await service.run(fake, graph: graph, target: "tunnel", fidelity: .look)
        _ = try await service.run(fake, graph: graph, target: "tunnel", fidelity: .look)
        #expect(await counter.runs == 1)

        graph = try graph.applying(.set("tunnel", "speed", .number(40)), registry: FlowKinds.registry).graph
        _ = try await service.run(fake, graph: graph, target: "tunnel", fidelity: .look)
        _ = try await service.run(fake, graph: graph, target: "tunnel", fidelity: .work)
        #expect(await counter.runs == 3)
    }
}
