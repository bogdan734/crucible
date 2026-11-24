import CrucibleCore
import Foundation
import Testing

@testable import CrucibleFlow

/// A tank of liquid as a component, read for the solver; and what a run of it says in numbers.
@Suite struct TankKindsTests {
    private func graph(_ values: [ParamKey: ParamValue] = [:]) throws -> ModelGraph {
        try ModelGraph().applying(.add(Component(id: "tank", kind: "tank", name: "Бак", values: values)), registry: FlowKinds.registry).graph
    }

    private func refusal(_ values: [ParamKey: ParamValue]) throws -> String? {
        do {
            _ = try TankKinds.setup(of: "tank", in: try graph(values), cells: 80)
            return nil
        } catch let problem as TankKinds.Problem { return problem.description }
    }

    @Test func aTankIsReadWithItsLiquidAndMotion() throws {
        // The tank as it is added, braked: 1 m long, 0.6 m high and 0.5 m across, 0.3 m of water at 20 °C (998.2 kg/m³, 1.0034 mm²/s)
        // under air at 20 °C (1.204 kg/m³, 15.2 mm²/s), losing 3 m/s every second, followed for 5 s on 80 cells.
        let read = try TankKinds.setup(of: "tank", in: try graph(["motion": .choice("brake")]), cells: 80)
        let setup = read.setup
        #expect(setup.length == 1 && setup.height == 0.6 && setup.level == 0.3 && setup.column == nil && read.width == 0.5)
        #expect(abs(setup.liquid.density - 998.2065) < 1e-3 && abs(setup.liquid.viscosity / 1.00337e-6 - 1) < 1e-5, "\(setup.liquid)")
        #expect(abs(setup.air.density - 1.2041) < 1e-3 && abs(setup.air.viscosity / 1.516e-5 - 1) < 0.01, "\(setup.air)")
        #expect(setup.motion == .brake(3) && setup.duration == 5 && setup.cells == 80 && setup.gravity == 9.80665 && setup.writes == 100)
        // Shaken twice a second 2 cm either way, glycerin at 30 °C with a column 0.2 m wide to 0.5 m.
        let shaken = try TankKinds.setup(
            of: "tank",
            in: try graph([
                "motion": .choice("shake"), "shakeAmplitude": .number(0.02), "shakeFrequency": .number(4 * .pi), "liquid": .choice("glycerin"),
                "temperature": .number(303.15), "columnWidth": .number(0.2), "columnHeight": .number(0.5),
            ]), cells: 40
        ).setup
        guard case .shake(let amplitude, let frequency) = shaken.motion else {
            Issue.record("\(shaken.motion)")
            return
        }
        #expect(amplitude == 0.02 && abs(frequency - 2) < 1e-12 && shaken.column == .init(width: 0.2, height: 0.5))
        #expect(abs(shaken.liquid.density - (1273 - 0.612 * 30)) < 1e-9 && shaken.liquid.viscosity > 4e-4, "\(shaken.liquid)")
    }

    @Test func aTankThatCannotRunSaysWhy() throws {
        // Nothing to move; a level at the top; a column no higher than the level, or wider than the tank; no liquid; ice.
        #expect(try refusal([:]) == "nothing would move: give the liquid a column to fall, or brake or shake the tank")
        #expect(try refusal(["motion": .choice("brake"), "deceleration": .number(0)]) == "nothing would move: give the liquid a column to fall, or brake or shake the tank")
        #expect(try refusal(["motion": .choice("shake"), "shakeAmplitude": .number(0)]) == "nothing would move: the shake's amplitude is 0")
        #expect(try refusal(["level": .number(0.6)]) == "the liquid's level, 0.6 m, is not under the tank's top at 0.6 m")
        #expect(try refusal(["columnWidth": .number(0.2), "columnHeight": .number(0.3)]) == "the column's height, 0.3 m, must be over the level, 0.3 m, and within the tank's 0.6 m")
        #expect(try refusal(["columnWidth": .number(0.2), "columnHeight": .number(0.7)]) == "the column's height, 0.7 m, must be over the level, 0.3 m, and within the tank's 0.6 m")
        #expect(try refusal(["columnWidth": .number(1), "columnHeight": .number(0.5)]) == "the column's width, 1 m, must be above 0 and under the tank's length, 1 m")
        #expect(try refusal(["columnHeight": .number(0.5)]) == "the column's width, 0 m, must be above 0 and under the tank's length, 1 m")
        #expect(try refusal(["level": .number(0), "motion": .choice("brake")]) == "the tank is empty: give it a level or a column of liquid")
        #expect(try refusal(["temperature": .number(268.15), "motion": .choice("brake")]) == "water is liquid from 0 to 100 °C")
        // A column alone moves, up to the tank's top; so does an empty tank with one.
        #expect(try refusal(["columnWidth": .number(0.2), "columnHeight": .number(0.5)]) == nil)
        #expect(try refusal(["columnWidth": .number(0.2), "columnHeight": .number(0.6)]) == nil)
        #expect(try refusal(["level": .number(0), "columnWidth": .number(0.2), "columnHeight": .number(0.5)]) == nil)
        #expect(throws: TankKinds.Problem("ball is not a tank")) {
            let other = try ModelGraph().applying(.add(Component(id: "ball", kind: "sphere", name: "ball")), registry: FlowKinds.registry).graph
            _ = try TankKinds.setup(of: "ball", in: other, cells: 80)
        }
    }

    @Test func theTankHoldsLiquidsNotAir() throws {
        guard case .choice(let liquids)? = TankKinds.tank.parameters.first(where: { $0.key == "liquid" })?.domain else {
            Issue.record("the liquid is a choice")
            return
        }
        #expect(liquids.map(\.id) == ["water", "glycerin", "oil_0w20", "oil_5w30", "oil_5w40", "oil_10w40", "oil_15w40", "oil_20w50"])
        #expect(FlowKinds.registry.spec("tank")?.parameters.map(\.key) == TankKinds.tank.parameters.map(\.key))
    }

    @Test func aRunIsToldInNumbers() {
        // A tank 2 m long and 0.5 m across on 4 cells, water 0.25 m deep with a column to 0.75 m in the first cell: 0.75 m² in the
        // slice, 375 kg. Three times written: the column, the surge at the far wall, and a tenth spilled. The push: 100 N/m for the
        // first second, falling to −300 N/m in half a second and staying: −300 at its strongest, −50 N/m on average, on 0.5 m of width.
        let setup = FoamTank.Setup(
            length: 2, height: 1, level: 0.25, column: .init(width: 0.5, height: 0.75), liquid: .init(density: 1000, viscosity: 1e-6),
            air: .init(density: 1.2, viscosity: 1.5e-5), duration: 2, cells: 4)
        let result = FoamTank.Result(
            times: [0, 1, 2], depths: [[0.75, 0.25, 0.25, 0.25], [0.3, 0.3, 0.3, 0.6], [0.4, 0.35, 0.3, 0.3]],
            force: [.init(time: 0, value: 100), .init(time: 1, value: 100), .init(time: 1.5, value: -300), .init(time: 2, value: -300)])
        let report = TankReport(setup: setup, width: 0.5, result: result)
        #expect(abs(report.mass - 375) < 1e-9 && report.left == (0.75, 0) && report.right == (0.6, 1))
        #expect(report.strongest == .init(time: 1.5, value: -150) && abs(report.meanPush + 25) < 1e-9, "\(report.meanPush)")
        #expect(abs(report.spilled - 0.1) < 1e-12 && report.arrival == 1)
        // The first wave by the theory at the mean depth, 0.375 m; the surface here passed its mean upward once only.
        #expect(abs(report.theoryPeriod - FoamTank.wavePeriod(number: 1, length: 2, depth: 0.375, gravity: 9.80665)) < 1e-12 && report.period == nil)
        // No column, no arrival; nothing lost, nothing spilled; no forces, no push.
        var level = setup
        level.column = nil
        let still = TankReport(setup: level, width: 0.5, result: .init(times: [0, 1], depths: [[0.25, 0.25, 0.25, 0.25], [0.2, 0.3, 0.3, 0.25]], force: []))
        #expect(still.arrival == nil && still.spilled == 0 && still.meanPush == 0 && still.strongest == .init(time: 0, value: 0))
    }
}
