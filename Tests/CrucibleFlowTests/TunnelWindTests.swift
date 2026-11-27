import CrucibleCore
import CrucibleGPU
import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleFlow

/// The tunnel's wind: the angle it blows at across the model, and its profile over the ground.
@Suite(.serialized) struct TunnelWindTests {
    private let budget = GPUBudget(capBytes: 17_000_000_000)

    /// A tunnel without a floor at 30 km/h with one body in it, and the tunnel's own numbers changed as asked.
    private func scene(_ tunnel: [ParamKey: ParamValue] = [:], body: Component) throws -> ModelGraph {
        var values: [ParamKey: ParamValue] = ["road": .choice("none")]
        values.merge(tunnel) { _, new in new }
        var graph = try ModelGraph().applying(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "tunnel", values: values)), registry: FlowKinds.registry).graph
        graph = try graph.applying(.add(body), registry: FlowKinds.registry).graph
        return graph
    }

    /// A box 0.6 m long and 0.2 m across and high, 0.75 m up, with its own numbers changed as asked.
    private func box(_ values: [ParamKey: ParamValue]) -> Component {
        var all: [ParamKey: ParamValue] = ["sizeX": .number(0.6), "sizeY": .number(0.2), "sizeZ": .number(0.2), "z": .number(0.75)]
        all.merge(values) { _, new in new }
        return Component(id: "box", kind: "box", name: "box", parent: "tunnel", values: all)
    }

    private func run(_ graph: ModelGraph) async throws -> [String: Measured] {
        try await TunnelSimulation(context: try GPUContext(), cells: [.look: 150_000]).run(graph, target: "tunnel", fidelity: .look) { _ in }.metrics
    }

    @Test func theTunnelsWindHasAnAngleAndAProfile() throws {
        // The wind blows along the model and the same at every height unless told; told a log profile, it is Richards and Hoxey's
        // with the tunnel's speed at the height it is measured at, 10 m, over grass.
        let ball = Component(id: "ball", kind: "sphere", name: "ball", parent: "tunnel")
        let plain = TunnelRig.conditions(try scene(body: ball), "tunnel")
        #expect(plain.windAngle == 0 && plain.profile == nil)
        let told = TunnelRig.conditions(try scene(["windAngle": .number(0.5), "windProfile": .choice("log"), "speed": .number(8)], body: ball), "tunnel")
        #expect(told.windAngle == 0.5 && told.profile == WindProfile(speed: 8, height: 10, roughness: 0.03))
        let low = TunnelRig.conditions(try scene(["windProfile": .choice("log"), "windHeight": .number(2), "roughness": .number(0.1)], body: ball), "tunnel")
        #expect(low.profile?.height == 2 && low.profile?.roughness == 0.1)
        // The angle is shown in degrees and holds half a turn either way.
        let angle = try #require(FlowKinds.windTunnel.parameters.first { $0.key == "windAngle" })
        guard case .number(_, let display, let hard, _) = angle.domain else {
            Issue.record("the wind's angle is a number")
            return
        }
        #expect(display == "deg" && hard == -Double.pi...Double.pi)
        #expect(angle.names[.ru]?.contains("угол ветра") == true && angle.names[.ru]?.contains("боковой ветер") == true)
    }

    @Test func theRoadRunsAlongTheModelUnderAWindAtAnAngle() {
        // A wind of 10 m/s along the model: the road runs with it. At 60° the car goes at 10 cos 60° = 5 m/s, and the road under it
        // runs along the car, which the tunnel sees turned 60° to the right: (2.5, −4.33, 0). Straight across, the road stands.
        #expect(TunnelWind.road(speed: 10, angle: 0) == SIMD3(10, 0, 0))
        #expect(simd_length(TunnelWind.road(speed: 10, angle: .pi / 3) - SIMD3(2.5, -4.330127018922193, 0)) < 1e-12)
        #expect(simd_length(TunnelWind.road(speed: 10, angle: .pi / 2)) < 1e-12)
        // 10 N along a wind that blows along the model's y and 2 N to the wind's left: 10 N along y and 2 N against x.
        let across = TunnelWind.metrics(along: 10, across: 2, angle: .pi / 2)
        #expect(across["side"]?.value == 2 && abs((across["forceX"]?.value ?? 0) + 2) < 1e-12 && abs((across["forceY"]?.value ?? 0) - 10) < 1e-12)
        #expect(across["side"]?.unit == "N" && across["forceX"]?.unit == "N" && across.count == 3)
        // At 30°: 10 cos 30° − 2 sin 30° along x, 10 sin 30° + 2 cos 30° along y. A wind along the model adds no numbers.
        let slanted = TunnelWind.metrics(along: 10, across: 2, angle: .pi / 6)
        #expect(abs((slanted["forceX"]?.value ?? 0) - 7.660254037844387) < 1e-12 && abs((slanted["forceY"]?.value ?? 0) - 6.732050807568877) < 1e-12)
        #expect(TunnelWind.metrics(along: 10, across: 2, angle: 0).isEmpty)
    }

    @Test func wheelsRollAlongTheCarWhateverTheWind() throws {
        // The sedan on a moving road under a wind at 30°: the road runs along the car at u cos 30°, and the bottom of each wheel
        // goes with it; the wheels' axles are the car's y, which the tunnel sees turned.
        var graph = FlowKinds.starterGraph()
        let preset = try #require(ShapePresets.all.first { $0.id == "sedan" })
        graph = try graph.applying(preset.make("tunnel", graph).command, registry: FlowKinds.registry).graph
        let bodies = ShapeCompiler.shapes(under: "tunnel", in: graph), turn = Double.pi / 6
        let program = try ShapeCompiler.compile(graph, bodies: bodies, registry: FlowKinds.registry, turn: turn)
        var setup = try TunnelSizing.setup(
            body: program.bounds, speed: 30, kinematicViscosity: 1.5e-5, soundSpeed: 340, cells: 1_000_000, budget: budget, road: .moving)
        setup.turn = turn
        let motions = TunnelSimulation.motions(bodies: bodies, graph: graph, setup: setup, spinWheels: true)
        let u = setup.units.uLattice, road = SIMD3(u * cos(turn) * cos(turn), -u * cos(turn) * sin(turn), 0), radiusCells = 0.32 / setup.units.dx
        #expect(simd_length((motions[15]?.velocity ?? .zero) - road) < 1e-12)
        let wheels = bodies.indices.filter { graph.components[bodies[$0]]?.kind == "wheel" }
        #expect(wheels.count == 4)
        for index in wheels {
            let motion = try #require(motions[UInt8(index + 1)])
            #expect(simd_length(simd_cross(motion.angularVelocity, [0, 0, -radiusCells]) - road) < 1e-12, "the contact patch goes with the road")
            #expect(abs(simd_dot(simd_normalize(motion.angularVelocity), SIMD3(sin(turn), cos(turn), 0)) + 1) < 1e-9, "\(motion.angularVelocity)")
            // The wheel's centre where the tunnel sees it: the car's place turned back by the wind's angle.
            let frame = ShapeFrame.parent(of: bodies[index], in: graph, registry: FlowKinds.registry).composed(with: ShapeFrame.local(of: bodies[index], in: graph, registry: FlowKinds.registry))
            let seen = SIMD3(cos(turn) * frame.translation.x + sin(turn) * frame.translation.y, -sin(turn) * frame.translation.x + cos(turn) * frame.translation.y, frame.translation.z)
            #expect(simd_length(motion.center - (seen - setup.origin) / setup.units.dx) < 1e-9)
        }
    }

    @Test func aBoxAcrossTheWindIsTheBoxTurned() async throws {
        // A box 0.6 m long and 0.2 m across, a metre off the model's origin. Turned by its own angle to lie across the stream, and
        // left along the model with the wind coming at 90°: the tunnel sees the same thing, and the lattice gives the same drag
        // within 2 %. Along the stream the same box drags far less on its small face.
        let turned = try await run(try scene(body: box(["rz": .number(-.pi / 2), "y": .number(-1)])))
        let blown = try await run(try scene(["windAngle": .number(.pi / 2)], body: box(["x": .number(1)])))
        let along = try await run(try scene(body: box(["x": .number(1)])))
        let (first, second, third) = (try #require(turned["drag"]?.value), try #require(blown["drag"]?.value), try #require(along["drag"]?.value))
        #expect(abs(second / first - 1) < 0.02, "turned \(first) N, blown across \(second) N")
        #expect(third < 0.6 * first, "along \(third) N")
        #expect(abs((blown["frontalArea"]?.value ?? 0) / 0.12 - 1) < 0.15, "\(blown["frontalArea"]?.value ?? 0) m²")
        // The wind blows along the model's y: that is where the drag pushes the box; the run along the model names no side force.
        let (forceX, forceY) = (try #require(blown["forceX"]?.value), try #require(blown["forceY"]?.value))
        #expect(abs(forceY / second - 1) < 0.1 && abs(forceX) < 0.1 * second && blown["side"] != nil, "x \(forceX) N, y \(forceY) N")
        #expect(along["side"] == nil && along["forceX"] == nil && turned["forceY"] == nil)
        // The Reynolds number goes by the length along the wind: the box's 0.2 m across the wind, its 0.6 m along.
        let (short, long) = (try #require(blown["reynolds"]?.value), try #require(along["reynolds"]?.value))
        #expect(abs(long / short - 3) < 0.05, "\(short) across, \(long) along")
    }

    @Test func theLiveTunnelKeepsTheWindsAngleWhenTheBodyChanges() throws {
        // The box under a wind at 90° shows the stream its long side, 0.6 × 0.2 m; made a little taller in the same tunnel, it still
        // does, and not the 0.2 × 0.2 m of its end.
        let graph = try scene(["windAngle": .number(.pi / 2)], body: box(["x": .number(1)]))
        let rig = try TunnelRig(context: try GPUContext(), graph: graph, tunnel: "tunnel", cells: 150_000)
        let cell = rig.setup.units.dx * rig.setup.units.dx
        #expect(rig.setup.turn == .pi / 2 && abs(Double(rig.shadows.all) * cell / 0.12 - 1) < 0.15, "\(Double(rig.shadows.all) * cell) m²")
        let taller = try graph.applying(.set("box", "sizeZ", .number(0.22)), registry: FlowKinds.registry).graph
        #expect(try rig.reshape(taller, tunnel: "tunnel"))
        #expect(abs(Double(rig.shadows.all) * cell / 0.132 - 1) < 0.15, "\(Double(rig.shadows.all) * cell) m²")
    }

    @Test func theReferenceRunTurnsTheBodiesToTheWind() throws {
        // What the reference run would solve for the box a metre along the model's x, on a moving road at 2 cm/s, slow enough to be
        // solved laminar. Under a wind at 90° the tunnel sees the box at (0, −1): its shadow is the long side's 0.12 m², its length
        // along the wind 0.2 m, and the tunnel is built round where it is seen: 3 of its largest size ahead and 6 behind, the same to
        // either side of y = −1.
        let reference = FoamTunnelSimulation(context: try GPUContext(), engine: FoamEngine(app: URL(fileURLWithPath: "/no/openfoam")), processes: 1)
        let speed = 0.02, slow: [ParamKey: ParamValue] = ["speed": .number(speed), "road": .choice("moving")]
        func plan(angle: Double) throws -> FoamTunnelSimulation.Plan {
            try reference.plan(try scene(slow.merging(["windAngle": .number(angle)]) { _, new in new }, body: box(["x": .number(1)])), target: "tunnel")
        }
        let (across, along) = (try plan(angle: .pi / 2), try plan(angle: 0))
        #expect(abs(across.frontalArea / 0.12 - 1) < 0.05 && abs(along.frontalArea / 0.04 - 1) < 0.05, "\(across.frontalArea), \(along.frontalArea)")
        #expect(abs(across.setup.length - 0.2) < 0.01 && abs(along.setup.length - 0.6) < 0.01 && abs(along.reynolds / across.reynolds - 3) < 0.1)
        #expect(abs(across.setup.low.x + 1.9) < 0.02 && abs(across.setup.high.x - 3.7) < 0.02, "\(across.setup.low) \(across.setup.high)")
        #expect(abs((across.setup.low.y + across.setup.high.y) / 2 + 1) < 0.01 && abs((along.setup.low.y + along.setup.high.y) / 2) < 0.01)
        #expect(abs(across.setup.area - across.frontalArea) < 1e-12 && across.conditions.windAngle == .pi / 2 && across.heated.isEmpty)
        // The Reynolds number is by the length along the wind, 0.2 m: 0.02 · 0.2 over the air's 1.46e-5 m²/s.
        #expect(abs(across.reynolds / (speed * 0.2 / across.fluid.kinematicViscosity) - 1) < 0.02 && abs(across.fluid.kinematicViscosity / 1.46e-5 - 1) < 0.01, "\(across.reynolds)")
        // Straight across, the road under the model stands; at 60° it runs along the model with half the wind's speed; along the
        // model it is the stream's own.
        #expect(across.setup.floor == .moving && simd_length(across.setup.roadVelocity ?? [9, 9, 9]) < 1e-9 && along.setup.roadVelocity == SIMD3(speed, 0, 0))
        let slanted = try plan(angle: .pi / 3)
        #expect(simd_length((slanted.setup.roadVelocity ?? .zero) - SIMD3(speed * 0.25, -speed * 0.5 * 0.75.squareRoot(), 0)) < 1e-12, "\(slanted.setup.roadVelocity ?? .zero)")
        #expect(across.setup.flow == .laminar && along.setup.flow == .laminar)
        // The numbers of a run that found Cd 1 and a side coefficient of 0.2: at the dynamic pressure ½ · 1.225 · 0.02² on the
        // shadow, the drag pushes the box along the model's y, where the wind goes, and the side force against its x.
        let found = FoamExternal.Result(drag: 1, lift: 0.1, side: 0.2, dragSwing: 0.02, cells: 1000, iterations: 10, residualP: 1e-5, residualU: 1e-6)
        let numbers = FoamTunnelSimulation.metrics(found, plan: across), pressure = 0.5 * across.fluid.density * speed * speed * across.frontalArea
        #expect(abs(across.fluid.density - 1.225) < 0.001 && numbers["cd"]?.value == 1 && numbers["cd"]?.uncertainty == 0.01 && numbers["cs"]?.value == 0.2)
        #expect(abs((numbers["drag"]?.value ?? 0) - pressure) < 1e-9 && abs((numbers["lift"]?.value ?? 0) - 0.1 * pressure) < 1e-9)
        #expect(abs((numbers["side"]?.value ?? 0) - 0.2 * pressure) < 1e-9 && abs((numbers["forceY"]?.value ?? 0) - pressure) < 1e-9)
        #expect(abs((numbers["forceX"]?.value ?? 0) + 0.2 * pressure) < 1e-9 && numbers["frontalArea"]?.value == across.frontalArea)
        #expect(numbers["reynolds"]?.value == across.reynolds && numbers["cells"]?.value == 1000 && numbers["residualP"]?.value == 1e-5 && numbers["residualU"]?.value == 1e-6)
        #expect(FoamTunnelSimulation.metrics(found, plan: along)["forceX"] == nil)
    }

    @Test func aWindWithAProfileIsSolvedWithTurbulenceOverTheFixedFloor() {
        // A box of a metre on the floor at Re 500 would be solved laminar: cubes of a quarter of it and no layers. A wind with a
        // profile brings its turbulence, however slow: the case is the turbulent one, over the fixed floor, with the wind's numbers.
        let cube = AABB(min: [-0.5, -0.5, 0], max: [0.5, 0.5, 1]), wind = WindProfile(speed: 0.0075, height: 10, roughness: 0.03)
        func setup(_ wind: WindProfile?, reynolds: Double = 500) -> FoamExternal.Setup {
            FoamTunnelSimulation.setup(surface: "", area: 1, bounds: cube, speed: 0.0075, viscosity: 1.5e-5, road: .fixed, reynolds: reynolds, wind: wind, processes: 8)
        }
        let (blown, still) = (setup(wind), setup(nil))
        #expect(blown.wind == wind && blown.floor == .fixed && blown.flow == .turbulent(intensity: 0.002, viscosityRatio: 10))
        #expect(blown.layers == 3 && blown.cell == 0.1 && blown.surfaceLevel == 5 && blown.iterations == 2500)
        #expect(still.wind == nil && still.flow == .laminar && still.layers == 0 && still.cell == 0.25 && still.iterations == 600)
        #expect(!FoamTunnelSimulation.laminar(reynolds: 500, wind: wind) && FoamTunnelSimulation.laminar(reynolds: 500, wind: nil))
        #expect(!FoamTunnelSimulation.laminar(reynolds: 1000, wind: nil) && FoamTunnelSimulation.laminar(reynolds: 999, wind: nil))
        // A fast stream is turbulent with or without it.
        #expect(setup(nil, reynolds: 5e5).flow == blown.flow && setup(wind, reynolds: 5e5).wind == wind)
    }

    @Test func aWindWithAProfileNeedsTheGroundAndTheReferenceRun() async throws {
        // A wind that grows with the height: over a moving road or with no floor it has no ground to grow from; over the fixed floor
        // the lattice still cannot carry it, and the reference run cannot yet with bodies that give off heat. None of these starts
        // OpenFOAM: the reference run is given none.
        let ball = Component(id: "ball", kind: "sphere", name: "ball", parent: "tunnel", values: ["z": .number(0.75)])
        let lattice = TunnelSimulation(context: try GPUContext(), cells: [.look: 150_000])
        let reference = FoamTunnelSimulation(context: try GPUContext(), engine: FoamEngine(app: URL(fileURLWithPath: "/no/openfoam")), processes: 1)
        for road in ["none", "moving"] {
            let graph = try scene(["windProfile": .choice("log"), "road": .choice(road)], body: ball)
            await #expect(throws: TunnelError.profileNeedsGround) { try await lattice.run(graph, target: "tunnel", fidelity: .look) { _ in } }
            await #expect(throws: TunnelError.profileNeedsGround) { try await reference.run(graph, target: "tunnel", fidelity: .reference) { _ in } }
        }
        let grounded = try scene(["windProfile": .choice("log"), "road": .choice("fixed")], body: ball)
        await #expect(throws: TunnelError.profileNeedsReference) { try await lattice.run(grounded, target: "tunnel", fidelity: .look) { _ in } }
        var hot = ball
        hot.values["heat"] = .number(10)
        hot.values["conductivity"] = .number(200)
        let heated = try scene(["windProfile": .choice("log"), "road": .choice("fixed")], body: hot)
        await #expect(throws: TunnelError.profileWithHeat) { try await reference.run(heated, target: "tunnel", fidelity: .reference) { _ in } }
    }
}
