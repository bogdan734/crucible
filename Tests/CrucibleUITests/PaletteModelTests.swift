import CrucibleCore
import CrucibleFlow
import CrucibleGeometry
import Testing

@testable import CrucibleUI

@MainActor @Suite struct PaletteModelTests {
    private func palette() -> PaletteModel {
        PaletteModel(store: ProjectStore(registry: FlowKinds.registry, graph: FlowKinds.starterGraph()))
    }

    @Test func findsAParameterByItsRussianName() {
        let first = palette().results(for: "скорость", selection: nil).first
        #expect(first?.component == "tunnel" && first?.key == "speed")
        #expect(first?.title == "Скорость потока" && first?.subtitle == "Труба" && first?.valueText == "108 км/ч")
    }

    @Test func prefersTheSelectedComponent() {
        #expect(palette().results(for: "положение x", selection: "body1").first?.component == "body1")
    }

    @Test func nothingFoundGivesNoResults() {
        #expect(palette().results(for: "квантовый телепорт", selection: nil).isEmpty)
    }
}

@Suite struct FlowKindsTests {
    @Test func starterGraphHasATunnelWithABody() {
        let graph = FlowKinds.starterGraph()
        #expect(graph.components.keys.sorted() == ["body1", "tunnel"])
        #expect(graph.components["body1"]?.parent == "tunnel")
    }

    @Test func everyKindIsRegistered() {
        let kinds = FlowKinds.registry.all.map(\.kind)
        #expect(kinds == (["wind_tunnel", "tank", "fan", "circuit", "program", "drone", "material", "engine", "fuel", "substance", "rocket", "site"] + ShapeKinds.all.map(\.kind)).sorted())
    }
}
