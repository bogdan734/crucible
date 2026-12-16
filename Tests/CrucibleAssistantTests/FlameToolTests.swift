import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Foundation
import Testing

@testable import CrucibleAssistant

/// `flame_speed`: the speed of a premixed flame asked of the chat, against what Cantera finds on the same mechanism.
@MainActor @Suite(.serialized) struct FlameToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let tools: ToolBox

    init() throws {
        tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
    }

    private func call(_ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: "flame_speed", arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func methaneInAirIsToldItsSpeedAndItsHeat() async {
        // Cantera on a fine grid: 0.3764 m/s at 1 atm, 300 K and equivalence ratio 1, the burned gas at 2231 K; the coarse grid is
        // within 3 % of the speed. The thickness is the temperature rise over its steepest slope, a few tenths of a millimetre.
        let before = store.graph.components.count
        let found = await call(["fuel": "methane", "accuracy": "quick"])
        #expect(found["error"] == nil && store.graph.components.count == before, "\(found)")
        #expect(abs(number(found["speedMs"]) / 0.3764 - 1) < 0.03, "\(found)")
        #expect(abs(number(found["burnedTemperatureK"]) - 2231) < 20 && found["fuel"]?.string == "CH4", "\(found)")
        #expect(number(found["gridPoints"]) < 250, "a coarse grid: \(found)")
        let thickness = number(found["flameThicknessMm"])
        #expect(thickness > 0.2 && thickness < 0.8, "\(thickness) mm")
        // The mass flux is the speed times the unburned gas's density: 27.63 kg/kmol at 1 atm and 300 K is 1.1226 kg/m³.
        #expect(abs(number(found["massFluxKgM2s"]) / (1.1226 * number(found["speedMs"])) - 1) < 0.002, "\(found)")
        #expect(found["trust"]?.string?.contains("GRI-Mech 3.0") == true)
    }

    @Test func aFuelIsNamedByItsNameOrItsFormula() async {
        let wrong = await call(["fuel": "octane"])
        #expect(wrong["error"]?.string?.contains("hydrogen, methane, ethane, ethylene or propane") == true, "\(wrong)")
        #expect(await call([:])["error"]?.string?.contains("fuel is needed") == true)
    }

    @Test func whatIsOutsideTheCheckedRangeIsRefused() async {
        for (key, value) in [("equivalenceRatio", 3.0), ("equivalenceRatio", 0.2), ("temperatureK", 250), ("temperatureK", 298), ("pressureBar", 40)] {
            let found = await call(["fuel": "methane", key: .number(value)])
            #expect(found["error"]?.string?.hasPrefix(key) == true, "\(key) \(value): \(found)")
        }
        #expect(await call(["fuel": "methane", "accuracy": "best"])["error"]?.string == "accuracy is quick, normal or fine")
    }
}
