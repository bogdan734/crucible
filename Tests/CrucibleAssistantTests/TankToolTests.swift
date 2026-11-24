import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

/// `tank_test`: a tank of the project let go, its waves and the push on its walls told in numbers; what is wrong with a tank is said.
@MainActor @Suite(.serialized) struct TankToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let tools: ToolBox

    init() {
        tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func aTankThatCannotRunIsToldWhy() async throws {
        // No tank yet; then one whose liquid has nothing to move it; cells out of range.
        #expect(await call("tank_test", [:])["error"]?.string == "there is no tank: add one with add_component kind tank")
        _ = await call("add_component", ["kind": "tank", "name": "Бак"])
        let tank = try #require(store.graph.components.values.first { $0.kind == "tank" })
        #expect(await call("tank_test", [:])["error"]?.string == "nothing would move: give the liquid a column to fall, or brake or shake the tank")
        #expect(await call("tank_test", ["tank": .string(tank.id.raw), "cells": 39])["error"]?.string == "cells must lie between 40 and 400")
        #expect(await call("tank_test", ["tank": .string(tank.id.raw), "cells": 401])["error"]?.string == "cells must lie between 40 and 400")
        // Its parameters are set in the words of the schema, with units.
        let set = await call("set_parameter", ["component": .string(tank.id.raw), "key": "deceleration", "value": "0.5 м/с²"])
        #expect(set["error"] == nil && store.graph.value(of: tank.id, key: "deceleration", registry: FlowKinds.registry) == .number(0.5), "\(set)")
        let shake = await call("set_parameter", ["component": .string(tank.id.raw), "key": "shakeFrequency", "value": "2 Гц"])
        #expect(shake["error"] == nil && store.graph.value(of: tank.id, key: "shakeFrequency", registry: FlowKinds.registry) == .number(4 * .pi), "\(shake)")
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func aBrakedTankTellsItsWaveAndPush() async throws {
        // The tank as added, 0.3 m of water in 1 m by 0.5 m across, braked at 0.5 m/s² for 3 s on 40 cells: 149.7 kg of water; its
        // first wave takes the theory's 1.319 s within 2 %; the walls are pushed forward by the water's mass times the braking, 74.9 N,
        // on average within 5 % (the 3 s are not whole swings) and by up to twice that; the water climbs the front wall, to under
        // 0.3 + 2 · 0.5 · 0.5 / 9.81 = 0.351 m, and none leaves.
        _ = await call("add_component", ["kind": "tank", "name": "Бак"])
        let tank = try #require(store.graph.components.values.first { $0.kind == "tank" })
        for (key, value) in [("motion", "brake"), ("deceleration", "0.5 m/s2"), ("duration", "3 s")] {
            let set = await call("set_parameter", ["component": .string(tank.id.raw), "key": .string(key), "value": .string(value)])
            #expect(set["error"] == nil, "\(set)")
        }
        let answer = await call("tank_test", ["cells": 40])
        #expect(answer["error"] == nil && answer["tank"]?.string == tank.id.raw, "\(answer)")
        #expect(abs(number(answer["liquidMassKg"]) / 149.73 - 1) < 0.001 && abs(number(answer["densityKgM3"]) - 998.2) < 0.1, "\(answer)")
        #expect(abs(number(answer["viscosityMm2S"]) - 1.003) < 0.001 && number(answer["cells"]) == 40, "\(answer)")
        let theory = FoamTank.wavePeriod(number: 1, length: 1, depth: 0.3, gravity: 9.80665)
        #expect(abs(number(answer["firstWaveTheoryS"]) / theory - 1) < 0.001 && abs(number(answer["firstWavePeriodS"]) / theory - 1) < 0.02, "\(answer)")
        #expect(abs(number(answer["meanPushN"]) / 74.87 - 1) < 0.05, "\(answer)")
        let strongest = number(answer["strongestPush"]?["newtons"])
        #expect(strongest > 1.2 * 74.87 && strongest < 2.1 * 74.87, "\(answer)")
        let front = number(answer["rightWall"]?["highestM"])
        #expect(front > 0.33 && front < 0.352 && number(answer["leftWall"]?["highestM"]) < 0.301, "\(answer)")
        #expect(answer["spilledShare"] == nil && answer["frontAtFarWallS"] == nil && answer["trust"]?.string?.contains("two-dimensional") == true)
        // With no cells named the tank is cut in a hundred along its length: here for a twentieth of a second.
        _ = await call("set_parameter", ["component": .string(tank.id.raw), "key": "duration", "value": "0.05 s"])
        #expect(number(await call("tank_test", [:])["cells"]) == 100)
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func aFallingColumnReachesTheFarWall() async throws {
        // A column of water 0.1 m wide and 0.2 m high let go in an empty tank 0.4 m long and 0.2 m across: 3.99 kg. Its front is at
        // the far wall, three widths away, after 0.22 s (Martin and Moyce's front runs three widths in about 0.2 s at this size); while
        // it falls the tank is pushed back, hardest before the front arrives; then the water climbs the far wall above the column's
        // own height.
        _ = await call("add_component", ["kind": "tank", "name": "Бак"])
        let tank = try #require(store.graph.components.values.first { $0.kind == "tank" })
        let values = [("length", "0.4 m"), ("height", "0.3 m"), ("width", "0.2 m"), ("level", "0 m"), ("columnWidth", "0.1 m"), ("columnHeight", "0.2 m"), ("duration", "1 s")]
        for (key, value) in values {
            let set = await call("set_parameter", ["component": .string(tank.id.raw), "key": .string(key), "value": .string(value)])
            #expect(set["error"] == nil, "\(set)")
        }
        let answer = await call("tank_test", ["cells": 40])
        let arrival = number(answer["frontAtFarWallS"])
        #expect(abs(number(answer["liquidMassKg"]) / 3.993 - 1) < 0.001 && arrival > 0.18 && arrival < 0.26, "\(answer)")
        #expect(number(answer["strongestPush"]?["newtons"]) < -10 && number(answer["strongestPush"]?["atS"]) < arrival, "\(answer)")
        #expect(number(answer["rightWall"]?["highestM"]) > 0.2 && number(answer["rightWall"]?["atS"]) > arrival, "\(answer)")
        #expect(answer["leftWall"] == ["highestM": 0.2, "atS": 0], "\(answer)")
        // What splashes over the top of the far wall is told: a few hundredths of the water.
        #expect(number(answer["spilledShare"]) > 0.02 && number(answer["spilledShare"]) < 0.15, "\(answer)")
    }
}
