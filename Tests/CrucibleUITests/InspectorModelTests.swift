import CrucibleCore
import CrucibleFlow
import Testing

@testable import CrucibleUI

@MainActor @Suite struct InspectorModelTests {
    private func model() -> InspectorModel {
        InspectorModel(store: ProjectStore(registry: FlowKinds.registry, graph: FlowKinds.starterGraph()))
    }

    private func row(_ model: InspectorModel, _ id: ComponentID, _ key: ParamKey) throws -> InspectorModel.Row {
        try #require(model.rows(for: id, level: .expert).first { $0.key == key })
    }

    private func stored(_ model: InspectorModel, _ id: ComponentID, _ key: ParamKey) -> ParamValue? {
        model.store.graph.value(of: id, key: key, registry: model.store.registry)
    }

    @Test func showsDisplayUnit() throws {
        let model = model()
        #expect(try row(model, "tunnel", "speed").valueText == "108 км/ч")
        #expect(try row(model, "tunnel", "temperature").valueText == "15 °C")
        #expect(try row(model, "tunnel", "pressure").valueText == "101,3 кПа")
        #expect(try row(model, "body1", "shape").valueText == "Сфера")
    }

    @Test func textFieldGetsTheNumberWithoutItsUnit() throws {
        let model = model()
        #expect(try row(model, "tunnel", "speed").editText == "108")
        #expect(try row(model, "tunnel", "temperature").editText == "15")
        #expect(try row(model, "tunnel", "pressure").editText == "101,3")
        #expect(try row(model, "body1", "sizeX").editText == "1")
        #expect(try row(model, "body1", "shape").editText == "Сфера")
        #expect(try row(model, "tunnel", "speed").title == "Скорость потока")
    }

    @Test func rowCarriesControlAndHint() throws {
        let speed = try row(model(), "tunnel", "speed")
        #expect(speed.control == .text(unit: "км/ч"))
        #expect(speed.hint == "обычно 36–252 км/ч")
        let shape = try row(model(), "body1", "shape")
        #expect(shape.control == .choice([
            .init(id: "sphere", title: "Сфера"), .init(id: "cylinder", title: "Цилиндр"), .init(id: "box", title: "Коробка"),
        ], selected: "sphere"))
    }

    @Test func commitParsesUnits() throws {
        let model = model()
        let result = model.commit("150 кПа", row: try row(model, "tunnel", "pressure"))
        #expect(stored(model, "tunnel", "pressure") == .number(150_000))
        guard case .applied(let warnings) = result else {
            Issue.record("rejected: \(result)")
            return
        }
        #expect(warnings == ["Необычное значение: обычно 90–105 кПа"])
    }

    @Test func commitErrorKeepsValue() throws {
        let model = model()
        let speed = try row(model, "tunnel", "speed")
        let before = model.store.graph

        #expect(model.commit("10 бар", row: speed) == .rejected("Эта единица не подходит к параметру"))
        #expect(model.commit("abc", row: speed) == .rejected("Не число: «abc»"))
        #expect(model.commit("500 км/ч", row: speed) == .rejected("Допустимо: 0–432 км/ч"))
        #expect(model.store.graph == before)
        #expect(model.store.journal.isEmpty)
    }

    @Test func choiceByAlias() throws {
        let model = model()
        let shape = try row(model, "body1", "shape")
        #expect(model.commit("цилиндр", row: shape) == .applied(warnings: []))
        #expect(stored(model, "body1", "shape") == .choice("cylinder"))
        #expect(model.commit("Куб", row: shape) == .applied(warnings: []))
        #expect(stored(model, "body1", "shape") == .choice("box"))
        #expect(model.commit("пирамида", row: shape) == .rejected("Допустимые варианты: сфера, цилиндр, коробка"))
        #expect(model.set(.choice("sphere"), row: shape) == .applied(warnings: []))
    }

    @Test func levelFiltersRows() {
        let model = model()
        #expect(model.rows(for: "body1", level: .novice).map(\.key.raw) == ["shape", "sizeX", "sizeY", "sizeZ"])
        #expect(model.rows(for: "body1", level: .expert).map(\.key.raw) == ["shape", "sizeX", "sizeY", "sizeZ", "x", "y", "z"])
        #expect(model.rows(for: "ghost", level: .expert).isEmpty)
    }

    @Test func integersAndFlags() throws {
        var registry = ComponentRegistry()
        try registry.register(
            ComponentSpec(
                kind: "thing", names: [.ru: "Штука"],
                parameters: [
                    ParameterSpec(key: "count", domain: .integer(1...16), defaultValue: .integer(4), names: [.ru: ["число"]]),
                    ParameterSpec(key: "boost", domain: .flag, defaultValue: .flag(false), names: [.ru: ["наддув"]]),
                ]))
        var graph = ModelGraph()
        graph = try graph.applying(.add(Component(id: "t", kind: "thing", name: "T")), registry: registry).graph
        let model = InspectorModel(store: ProjectStore(registry: registry, graph: graph))

        let count = try row(model, "t", "count")
        #expect(model.commit("6", row: count) == .applied(warnings: []))
        #expect(model.commit("шесть", row: count) == .rejected("Нужно целое число"))
        #expect(model.commit("99", row: count) == .rejected("Допустимо: 1–16"))
        #expect(stored(model, "t", "count") == .integer(6))

        let boost = try row(model, "t", "boost")
        #expect(boost.control == .flag(false))
        #expect(model.commit("да", row: boost) == .rejected("Этот параметр переключается кнопкой"))
        #expect(model.set(.flag(true), row: boost) == .applied(warnings: []))
        #expect(try row(model, "t", "boost").control == .flag(true))
    }
}
