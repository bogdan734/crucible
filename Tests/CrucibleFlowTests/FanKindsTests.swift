import CrucibleCore
import Foundation
import Testing
import simd

@testable import CrucibleFlow

/// A fan as a component of the model, read for the solver.
@Suite struct FanKindsTests {
    private func graph(_ fans: [(ComponentID, [ParamKey: ParamValue])]) throws -> ModelGraph {
        var graph = try ModelGraph().applying(.add(Component(id: "tunnel", kind: "wind_tunnel", name: "tunnel")), registry: FlowKinds.registry).graph
        for (id, values) in fans {
            graph = try graph.applying(.add(Component(id: id, kind: "fan", name: id.raw, parent: "tunnel", values: values)), registry: FlowKinds.registry).graph
        }
        return graph
    }

    private func refusal(_ values: [ParamKey: ParamValue]) throws -> String? {
        do {
            _ = try FanKinds.fan("fan", in: try graph([("fan", values)]))
            return nil
        } catch let problem as FanKinds.Problem { return problem.description }
    }

    @Test func aFanIsReadByItsPassport() throws {
        // The fan as it is added: 120 mm across and 25 mm deep at the origin, blowing along the model's x, with a straight curve
        // from 30 Pa shut off to 0.03 m³/s (108 m³/h) with nothing in its way; it sweeps π 0.06² m².
        let fan = try FanKinds.fan("fan", in: try graph([("fan", [:])]))
        #expect(fan.id == "fan" && fan.centre == .zero && fan.direction == SIMD3(1, 0, 0) && fan.radius == 0.06 && fan.hub == 0 && fan.depth == 0.025)
        #expect(fan.curve == (try FanCurve.linear(freeFlow: 0.03, shutOff: 30)) && abs(fan.area - .pi * 0.0036) < 1e-12)
        // Placed, turned to blow along y and tilted up by 30°, with a hub of 40 mm.
        let placed = try FanKinds.fan(
            "fan",
            in: try graph([("fan", ["x": .number(1), "y": .number(-0.5), "z": .number(0.3), "azimuth": .number(.pi / 2), "elevation": .number(.pi / 6), "hub": .number(0.04)])]))
        #expect(placed.centre == SIMD3(1, -0.5, 0.3) && simd_length(placed.direction - SIMD3(0, 0.75.squareRoot(), 0.5)) < 1e-12 && placed.hub == 0.02)
        #expect(abs(placed.area - .pi * (0.0036 - 0.0004)) < 1e-12)
    }

    @Test func aFanIsReadByItsCurveOrItsThrust() throws {
        // The curve in words, the flows in m³/h: three points, straight between them.
        let curved = try FanKinds.fan("fan", in: try graph([("fan", ["drive": .choice("curve"), "curve": .text("0 40; 36 35; 108 0")])]))
        #expect(curved.curve.points == [.init(flow: 0, pressure: 40), .init(flow: 0.01, pressure: 35), .init(flow: 0.03, pressure: 0)])
        // A propeller of 250 mm pushing 5 N: the same pressure, thrust over the swept area, whatever passes.
        let propeller = try FanKinds.fan("fan", in: try graph([("fan", ["drive": .choice("thrust"), "thrust": .number(5), "diameter": .number(0.25)])]))
        let jump = 5 / (.pi * 0.125 * 0.125)
        #expect(propeller.curve.points.count == 2 && propeller.curve.points.allSatisfy { abs($0.pressure - jump) < 1e-9 } && propeller.curve.points[1].flow == 1e9)
        // With a hub of 50 mm the same thrust is on the ring the blades sweep alone.
        let hubbed = try FanKinds.fan("fan", in: try graph([("fan", ["drive": .choice("thrust"), "thrust": .number(5), "diameter": .number(0.25), "hub": .number(0.05)])]))
        #expect(abs(hubbed.curve.points[0].pressure - 5 / (.pi * (0.125 * 0.125 - 0.025 * 0.025))) < 1e-9)
        // The passport's two numbers are not asked of a propeller, nor a curve of a fan given by its passport.
        #expect(try refusal(["drive": .choice("thrust"), "curve": .text("nonsense")]) == nil)
    }

    @Test func aFanThatCannotBlowSaysWhy() throws {
        #expect(try refusal(["hub": .number(0.12)]) == "the hub, 120 mm, leaves no blades in a fan of 120 mm")
        #expect(try refusal(["drive": .choice("curve")]) == "a fan's curve is pairs of a flow in m3/h and a pressure in Pa, as \"0 30; 54 20; 108 0\": ")
        #expect(try refusal(["drive": .choice("curve"), "curve": .text("0 30; 54")]) == "a fan's curve is pairs of a flow in m3/h and a pressure in Pa, as \"0 30; 54 20; 108 0\": 0 30; 54")
        #expect(try refusal(["drive": .choice("curve"), "curve": .text("0 30")]) == "a fan's curve needs two points or more, it has 1")
        #expect(try refusal(["drive": .choice("curve"), "curve": .text("54 20; 0 30")]) == "a fan's curve needs rising flows, 0 m3/s comes after 0.015")
        #expect(throws: FanKinds.Problem("tunnel is not a fan")) { try FanKinds.fan("tunnel", in: try graph([])) }
    }

    @Test func theFansOfATunnelAreItsOwn() throws {
        // Two fans under the tunnel, by id; one elsewhere is not the tunnel's.
        var model = try graph([("b", ["x": .number(2)]), ("a", ["x": .number(1)])])
        model = try model.applying(.add(Component(id: "loose", kind: "fan", name: "loose")), registry: FlowKinds.registry).graph
        // A ball under the tunnel is not one of its fans.
        model = try model.applying(.add(Component(id: "ball", kind: "sphere", name: "ball", parent: "tunnel")), registry: FlowKinds.registry).graph
        #expect(try FanKinds.fans(under: "tunnel", in: model).map(\.id) == ["a", "b"] && FanKinds.fans(under: "tunnel", in: model).map(\.centre.x) == [1, 2])
        #expect(try FanKinds.fans(under: "tunnel", in: try graph([])).isEmpty)
        // The kind is registered with the others, and its flow is shown in cubic metres an hour.
        #expect(FlowKinds.registry.spec("fan")?.parameters.map(\.key) == FanKinds.fan.parameters.map(\.key))
        guard case .number(_, let display, _, _)? = FanKinds.fan.parameters.first(where: { $0.key == "freeFlow" })?.domain else {
            Issue.record("the free flow is a number")
            return
        }
        #expect(display == "m3/h")
    }
}
