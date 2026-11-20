import CrucibleCore
import CrucibleGPU
import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleFlow

/// The tunnel's reference runs on OpenFOAM: the air round the bodies as the tunnel has it, a sphere's drag as measured, the
/// numbers with the mesh, the residuals and the time, the run's progress as it goes.
@Suite(.serialized) struct FoamTunnelSimulationTests {
    private final class Progress: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Double] = []
        func add(_ value: Double) { lock.withLock { values.append(value) } }
        var seen: [Double] { lock.withLock { values } }
    }

    @Test func theAirIsTheTunnelsRoundTheBodies() {
        // A car-sized box on a moving road at Re 9 million: turbulent, the floor at z 0 moving with the air; 3 S ahead, 6 S
        // behind and 2.5 S to the sides and up, S its length of 4.5 m; cubes of S/10.
        let car = AABB(min: [0, -0.9, 0], max: [4.5, 0.9, 1.5])
        let road = FoamTunnelSimulation.setup(surface: "", area: 2.4, bounds: car, speed: 30, viscosity: 1.5e-5, road: .moving, reynolds: 9e6, processes: 8)
        #expect(road.floor == .moving && road.low == SIMD3(-13.5, -12.15, 0) && road.high == SIMD3(31.5, 12.15, 12.75))
        #expect(road.flow == .turbulent(intensity: 0.002, viscosityRatio: 10) && road.cell == 0.45 && road.layers == 3 && road.iterations == 2500)
        #expect(road.area == 2.4 && road.length == 4.5 && road.speed == 30)
        // In free air at Re 500: laminar, no floor, the air below the body too; cubes of S/4.
        let free = FoamTunnelSimulation.setup(surface: "", area: 2.4, bounds: car, speed: 1, viscosity: 1.5e-5, road: .none, reynolds: 500, processes: 8)
        #expect(free.floor == .none && free.flow == .laminar && free.low.z == -11.25 && free.cell == 1.125 && free.layers == 0)
    }

    @Test func aCompactBodyBlocksAHundredthOfTheTunnelAtMost() {
        // A cube of 1 m on the floor with the walls 2.5 m off would block 4.8 % of the tunnel, a ball of 1 m in free air 2.2 %; the
        // slip walls squeeze the air past them and raise their drag (the Ahmed body's by 2.5 % at 2.5 % blocked). The walls go out
        // until the shadow is a hundredth of the section, and no farther.
        let cube = AABB(min: [0, -0.5, 0], max: [1, 0.5, 1]), ball = AABB(min: [-0.5, -0.5, -0.5], max: [0.5, 0.5, 0.5])
        for (bounds, area, road) in [(cube, 1.0, RoadMode.fixed), (ball, Double.pi / 4, RoadMode.none)] {
            let setup = FoamTunnelSimulation.setup(surface: "", area: area, bounds: bounds, speed: 30, viscosity: 1.5e-5, road: road, reynolds: 2e6, processes: 8)
            let blocked = area / ((setup.high.y - setup.low.y) * (setup.high.z - setup.low.z))
            #expect(abs(blocked - 0.01) < 1e-9, "\(road): \(blocked)")
            #expect(setup.low.x == bounds.min.x - 3 && setup.high.x == bounds.max.x + 6, "ahead and behind as before")
        }
    }

    @Test func aHeatedBodyNeedsItsConductivity() throws {
        // A ball giving off 5 W with no conductivity cannot carry its heat to its surface: refused before anything is meshed. Its
        // neighbour, which gives off nothing, needs none.
        func graph(_ hot: [ParamKey: ParamValue]) throws -> ModelGraph {
            var graph = ModelGraph()
            for component in [
                Component(id: "tunnel", kind: "wind_tunnel", name: "tunnel"), Component(id: "hot", kind: "sphere", name: "hot", parent: "tunnel", values: hot),
                Component(id: "cold", kind: "sphere", name: "cold", parent: "tunnel", values: ["x": .number(3)]),
            ] { graph = try graph.applying(.add(component), registry: FlowKinds.registry).graph }
            return graph
        }
        #expect(throws: TunnelError.heatedWithoutConductivity("hot")) { try FoamTunnelSimulation.heated(["hot", "cold"], in: try graph(["heat": .number(5)])) }
        let found = try FoamTunnelSimulation.heated(["hot", "cold"], in: try graph(["heat": .number(5), "conductivity": .number(200)]))
        #expect(found.count == 1 && found.first?.id == "hot" && found.first?.power == 5 && found.first?.conductivity == 200, "\(found)")
    }

    @Test func theBodiesHeatIsTheirsTogether() {
        // Two bodies giving 2.5 W and 1.5 W to air at 290 K, the hotter at 330 K: 4 W into the air, the hottest point 330 K, and 10 K/W
        // between it and the air for the 4 W together.
        let heat = [FoamHeatedBodies.Heat(toAir: 2.5, surface: 325, hottest: 330), FoamHeatedBodies.Heat(toAir: 1.5, surface: 300, hottest: 301)]
        let metrics = FoamTunnelSimulation.heatMetrics(heat, power: 4, air: 290)
        #expect(metrics["heat"] == Measured(4, "W") && metrics["hottest"] == Measured(330, "degC"))
        #expect(metrics["thermalResistance"] == Measured(10, "K/W"))
    }

    @Test func theResidualsAreTheLastOnes() {
        // The pressure's last initial residual, and the largest of the velocity's last three.
        let log = """
            smoothSolver:  Solving for Ux, Initial residual = 0.5, Final residual = 0.01, No Iterations 2
            GAMG:  Solving for p, Initial residual = 0.4, Final residual = 0.003, No Iterations 5
            smoothSolver:  Solving for Ux, Initial residual = 2e-05, Final residual = 1e-07, No Iterations 2
            smoothSolver:  Solving for Uy, Initial residual = 3e-05, Final residual = 1e-07, No Iterations 2
            smoothSolver:  Solving for Uz, Initial residual = 1e-05, Final residual = 1e-07, No Iterations 2
            GAMG:  Solving for p, Initial residual = 7e-06, Final residual = 5e-08, No Iterations 4
            """
        let found = FoamExternal.residuals(log)
        #expect(found.pressure == 7e-6 && found.velocity == 3e-5)
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func aSphereInTheTunnelDragsAsMeasured() async throws {
        // r 1 cm at 0.075 m/s in the tunnel's air (15 °C, 101.3 kPa): Re 102.7, Cd by Schiller and Naumann within 5 %; the answer
        // names the cells, the residuals and the seconds; the progress rises to the end.
        var graph = ModelGraph()
        graph = try graph.applying(
            .add(Component(id: "tunnel", kind: "wind_tunnel", name: "tunnel", values: ["speed": .number(0.075), "road": .choice("none")])),
            registry: FlowKinds.registry).graph
        graph = try graph.applying(
            .add(Component(id: "ball", kind: "sphere", name: "ball", parent: "tunnel", values: ["radius": .number(0.01)])), registry: FlowKinds.registry).graph
        let progress = Progress()
        let result = try await FoamTunnelSimulation(context: try GPUContext(), processes: 2).run(
            graph, target: "tunnel", fidelity: .reference, progress: { progress.add($0) })
        let reynolds = try #require(result.metrics["reynolds"]?.value)
        #expect(abs(reynolds / 102.7 - 1) < 0.005, "\(reynolds)")
        let expected = 24 / reynolds * (1 + 0.15 * pow(reynolds, 0.687))
        let cd = try #require(result.metrics["cd"]?.value)
        #expect(abs(cd / expected - 1) < 0.05, "\(result.metrics)")
        // The force in newtons: Cd on the shadow πr² at the air's dynamic pressure, ρ 1.225 kg/m³.
        let drag = try #require(result.metrics["drag"]?.value)
        #expect(abs(drag / (cd * 0.5 * 1.225 * 0.075 * 0.075 * .pi * 0.01 * 0.01) - 1) < 0.01, "\(drag) N")
        #expect(["cells", "residualP", "residualU", "seconds"].allSatisfy { result.metrics[$0] != nil }, "\(result.metrics.keys)")
        let seen = progress.seen
        #expect(zip(seen, seen.dropFirst()).allSatisfy { $0 <= $1 } && (seen.last ?? 0) > 0.9, "\(seen)")
    }
}
