import CrucibleCore
import CrucibleFlow
import CrucibleGas
import CrucibleGeometry
import CrucibleRocket
import Foundation
import Testing

@testable import CrucibleAssistant

/// `rocket_wave_drag`: a rocket's nose in a supersonic stream on a flow solver, its pressure drag kept with the rocket for its flights.
@MainActor @Suite(.serialized) struct RocketWaveDragToolTests {
    private let store = ProjectStore(registry: FlowKinds.registry)
    private let tools: ToolBox

    init() {
        tools = ToolBox(store: store, presets: ShapePresets.all, library: nil, runner: nil)
    }

    private func call(_ name: String, _ arguments: JSONValue) async -> JSONValue {
        await tools.call(ToolCall(id: "call", name: name, arguments: arguments), turn: UUID()).result
    }

    private func number(_ value: JSONValue?) -> Double { value?.number ?? .nan }

    @Test func whatCannotBeRunIsSaid() async throws {
        #expect(await call("rocket_wave_drag", [:])["error"]?.string == "there is no rocket: add one with load_preset (model-c6, hpr-h128)")
        _ = await call("load_preset", ["preset": "model-c6"])
        for machs: JSONValue in [[1.1, 2], [2, 7], [], [2, 2], [1.5, 2, 2.5, 3, 4, 5, 6]] {
            #expect(await call("rocket_wave_drag", ["machs": machs])["error"]?.string == "machs are one to six different Mach numbers from 1.2 to 6", "\(machs)")
        }
        #expect(await call("rocket_wave_drag", ["cellsPerCaliber": 4])["error"]?.string == "cellsPerCaliber lies between 8 and 32")
        #expect(await call("rocket_wave_drag", ["cellsPerCaliber": 40])["error"]?.string == "cellsPerCaliber lies between 8 and 32")
    }

    @Test(.enabled(if: FoamEngine.isAvailable(), "OpenFOAM is not in vendor/openfoam"))
    func aConicalNosesDragIsFoundAndKept() async throws {
        // The 25 mm model with its nose made a cone, at Mach 2 on 8 cells to the caliber: the pressure on the nose drags within 8 %
        // of its cone's by Taylor and Maccoll, which the answer names beside it; the rocket keeps the number as its waveDrag, its
        // flights' airframe has it, and undo takes it back.
        _ = await call("load_preset", ["preset": "model-c6"])
        let rocket = try #require(store.graph.components.values.first { $0.kind == "rocket" })
        _ = await call("set_parameter", ["component": .string(rocket.id.raw), "key": "noseShape", "value": "cone"])
        let answer = await call("rocket_wave_drag", ["machs": [2], "cellsPerCaliber": 8])
        guard case .array(let rows)? = answer["waveDrag"], let row = rows.first, rows.count == 1 else {
            Issue.record("no table: \(answer)")
            return
        }
        let nose = try RocketKinds.vehicle(of: rocket.id, in: store.graph, registry: store.registry).stage.airframe.nose
        let exact = try GasDynamics.cone(mach: 2, halfAngle: atan(nose.diameter / 2 / nose.length), gamma: 1.4)
        let cone = (exact.surfacePressure - 1) / 2.8
        #expect(number(row["mach"]) == 2 && abs(number(row["coneOfItsLength"]) / cone - 1) < 1e-3 && abs(number(row["coefficient"]) / cone - 1) < 0.08, "\(row) against \(cone)")
        #expect(answer["rocket"]?.string == rocket.id.raw && answer["trust"]?.string?.contains("Without viscosity") == true)
        let kept = try RocketKinds.vehicle(of: rocket.id, in: store.graph, registry: store.registry).stage.airframe.waveDrag
        #expect(kept?.count == 1 && kept?.first?.mach == 2 && abs((kept?.first?.coefficient ?? 0) - number(row["coefficient"])) < 1e-4, "\(kept ?? [])")
        _ = await call("undo", [:])
        #expect(try RocketKinds.vehicle(of: rocket.id, in: store.graph, registry: store.registry).stage.airframe.waveDrag == nil)
    }
}
