import CrucibleCore
import CrucibleGPU
import CrucibleGeometry
import Foundation
import Testing
import simd

@testable import CrucibleFlow

/// Fans in the app's tunnel: carried into the reference run as the tunnel sees them, refused where they cannot blow, and named as
/// left out by the lattice, which does not blow.
@Suite(.serialized) struct TunnelFanTests {
    /// A tunnel at 2 cm/s, slow enough to be solved laminar, with a box 0.6 m long 0.75 m up and a fan called cooler.
    private func scene(_ tunnel: [ParamKey: ParamValue] = [:], fan: [ParamKey: ParamValue]) throws -> ModelGraph {
        var values: [ParamKey: ParamValue] = ["road": .choice("none"), "speed": .number(0.02)]
        values.merge(tunnel) { _, new in new }
        let parts = [
            Component(id: "tunnel", kind: "wind_tunnel", name: "tunnel", values: values),
            Component(id: "box", kind: "box", name: "box", parent: "tunnel", values: ["sizeX": .number(0.6), "sizeY": .number(0.2), "sizeZ": .number(0.2), "z": .number(0.75)]),
            Component(id: "cooler", kind: "fan", name: "cooler", parent: "tunnel", values: fan),
        ]
        var graph = ModelGraph()
        for part in parts { graph = try graph.applying(.add(part), registry: FlowKinds.registry).graph }
        return graph
    }

    private func reference() throws -> FoamTunnelSimulation {
        FoamTunnelSimulation(context: try GPUContext(), engine: FoamEngine(app: URL(fileURLWithPath: "/no/openfoam")), processes: 1)
    }

    @Test func theReferenceRunCarriesTheTunnelsFans() throws {
        // A fan of 120 mm a metre ahead of the box and half a metre to its left, blowing along the model's x: the case has it as
        // fan0, where it is, with its curve and the air's density for its pressures.
        let place: [ParamKey: ParamValue] = ["x": .number(-1), "y": .number(0.5), "z": .number(0.75)]
        let plan = try reference().plan(try scene(fan: place), target: "tunnel")
        let curve = try FanCurve.linear(freeFlow: 0.03, shutOff: 30)
        #expect(plan.setup.fans == [FoamExternal.Fan(name: "fan0", centre: [-1, 0.5, 0.75], direction: [1, 0, 0], radius: 0.06, depth: 0.025, curve: curve)])
        #expect(abs(plan.setup.density - 1.225) < 0.001 && plan.fans.map(\.id) == ["cooler"] && plan.setup.density == plan.fluid.density)
        // Under a wind at 90° the tunnel sees the fan where it sees the model: at (0.5, 1), blowing along −y.
        let turned = try reference().plan(try scene(["windAngle": .number(.pi / 2)], fan: place), target: "tunnel")
        let seen = try #require(turned.setup.fans.first)
        #expect(simd_length(seen.centre - SIMD3(0.5, 1, 0.75)) < 1e-12 && simd_length(seen.direction - SIMD3(0, -1, 0)) < 1e-12 && turned.fans.first?.centre == SIMD3(-1, 0.5, 0.75))
        // The numbers of a run in which the fan settled at 0.02 m³/s and 10 Pa: its thrust is that pressure on the π 0.06² m² it sweeps.
        var found = FoamExternal.Result(drag: 1, lift: 0, side: 0, dragSwing: 0, cells: 1000, iterations: 10, residualP: 1e-5, residualU: 1e-6)
        found.fans = ["fan0": .init(flow: 0.02, pressure: 10)]
        let numbers = FoamTunnelSimulation.metrics(found, plan: plan)
        #expect(numbers["fanFlow:cooler"]?.value == 0.02 && numbers["fanFlow:cooler"]?.unit == "m3/s" && numbers["fanPressure:cooler"]?.value == 10)
        #expect(abs((numbers["fanThrust:cooler"]?.value ?? 0) - 10 * .pi * 0.0036) < 1e-12 && numbers["fanPressure:cooler"]?.unit == "Pa" && numbers["fanThrust:cooler"]?.unit == "N")
        // A fan the solver said nothing of gets no numbers.
        found.fans = [:]
        #expect(FoamTunnelSimulation.metrics(found, plan: plan)["fanFlow:cooler"] == nil)
    }

    @Test func theTunnelsAirIsWidenedToHoldAFan() throws {
        // The box's own tunnel starts 1.8 m ahead of it. A fan 5 m ahead of the box gets four of its diameters of air all round it:
        // the tunnel starts at −5.48 m, and the point named as air moves with its corner. Over a floor the air starts at the floor.
        let near = try reference().plan(try scene(fan: ["x": .number(-1), "z": .number(0.75)]), target: "tunnel")
        let far = try reference().plan(try scene(fan: ["x": .number(-5), "z": .number(0.75)]), target: "tunnel")
        #expect(abs(near.setup.low.x + 2.1) < 0.02 && abs(far.setup.low.x + 5.48) < 1e-9 && far.setup.high == near.setup.high, "\(near.setup.low) \(far.setup.low)")
        #expect(far.setup.air == far.setup.low + far.setup.cell / 2 && far.setup.low.y == near.setup.low.y && far.setup.low.z == near.setup.low.z)
        let high = try reference().plan(try scene(fan: ["x": .number(1), "y": .number(4), "z": .number(6)]), target: "tunnel")
        #expect(abs(high.setup.high.y - 4.48) < 1e-9 && abs(high.setup.high.z - 6.48) < 1e-9 && high.setup.low == near.setup.low)
        let floored = try reference().plan(try scene(["road": .choice("fixed")], fan: ["x": .number(-5), "z": .number(0.2)]), target: "tunnel")
        #expect(floored.setup.low.z == 0 && abs(floored.setup.low.x + 5.48) < 1e-9 && floored.setup.air.z == floored.setup.cell / 2)
    }

    @Test func aFanThatCannotBlowIsRefused() throws {
        // In air that stands still the reference run has no stream to carry the fan's air away; a hub as wide as the fan leaves no
        // blades. Neither starts OpenFOAM.
        #expect(throws: TunnelError.fanInStillAir) { try reference().plan(try scene(["speed": .number(0)], fan: [:]), target: "tunnel") }
        #expect(throws: TunnelError.fan("the hub, 120 mm, leaves no blades in a fan of 120 mm")) {
            try reference().plan(try scene(fan: ["hub": .number(0.12)]), target: "tunnel")
        }
    }

    @Test func theLatticeSaysItLeftTheFansOut() async throws {
        // The lattice does not blow: its run of a tunnel with a fan names one fan left out, and a tunnel without fans names none.
        let lattice = TunnelSimulation(context: try GPUContext(), cells: [.look: 150_000])
        // A fan that is not in the tunnel is not the tunnel's to leave out.
        let model = try scene(["speed": .number(30)], fan: [:]).applying(.add(Component(id: "loose", kind: "fan", name: "loose")), registry: FlowKinds.registry).graph
        let with = try await lattice.run(model, target: "tunnel", fidelity: .look) { _ in }
        #expect(with.metrics["fansLeftOut"]?.value == 1 && (with.metrics["cd"]?.value ?? 0) > 0)
        let without = try await lattice.run(FlowKinds.starterGraph(), target: "tunnel", fidelity: .look) { _ in }
        #expect(without.metrics["fansLeftOut"] == nil)
    }
}
