import CrucibleCore
import CrucibleFlow
import Testing

@testable import CrucibleUI

@MainActor @Suite struct CompareModelTests {
    private let registry = FlowKinds.registry

    private func record(_ graph: ModelGraph, cd: Double, drag: Double) -> RunRecord {
        let result = RunResult(
            kind: "tunnel", fidelity: .look, metrics: ["cd": Measured(cd, "1"), "drag": Measured(drag, "N")], series: [:])
        return RunRecord(label: "run", target: "tunnel", result: result, model: graph)
    }

    @Test func listsChangedParameters() throws {
        let before = FlowKinds.starterGraph()
        var after = try before.applying(.set("body1", "radius", .number(0.6)), registry: registry).graph
        after = try after.applying(.add(Component(id: "box1", kind: "box", name: "Брусок 1", parent: "tunnel")), registry: registry).graph
        let model = CompareModel(a: record(before, cd: 0.4, drag: 100), b: record(after, cd: 0.3, drag: 80), registry: registry)
        #expect(model.changes == [
            .init(component: "Шар", parameter: "Радиус", a: "0,5 м", b: "0,6 м"),
            .init(component: "Брусок 1", parameter: "деталь", a: "нет", b: "добавлена"),
        ])
    }

    @Test func deltaSign() {
        let graph = FlowKinds.starterGraph()
        let model = CompareModel(a: record(graph, cd: 0.4, drag: 100), b: record(graph, cd: 0.3, drag: 112), registry: registry)
        #expect(model.metrics.map(\.change) == ["−25 %", "+12 %"])
        #expect(model.metrics.map(\.title) == ["Cd", "Сопротивление"])
        #expect(model.metrics[1].a == "100 Н" && model.changes.isEmpty)
    }
}
