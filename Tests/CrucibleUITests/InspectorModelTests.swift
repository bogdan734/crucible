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
        #expect(try row(model, "body1", "mode").valueText == "Добавить")
        #expect(try row(model, "body1", "radius").valueText == "0,5 м")
        #expect(try row(model, "body1", "rx").valueText == "0°")
    }

    @Test func textFieldGetsTheNumberWithoutItsUnit() throws {
        let model = model()
        #expect(try row(model, "tunnel", "speed").editText == "108")
        #expect(try row(model, "tunnel", "temperature").editText == "15")
        #expect(try row(model, "tunnel", "pressure").editText == "101,3")
        #expect(try row(model, "body1", "radius").editText == "0,5")
        #expect(try row(model, "body1", "mode").editText == "Добавить")
        #expect(try row(model, "tunnel", "speed").title == "Скорость потока")
    }

    @Test func rowCarriesControlAndHint() throws {
        let speed = try row(model(), "tunnel", "speed")
        #expect(speed.control == .text(unit: "км/ч"))
        #expect(speed.hint == "обычно 36–252 км/ч")
        let mode = try row(model(), "body1", "mode")
        #expect(mode.control == .choice([
            .init(id: "add", title: "Добавить"), .init(id: "cut", title: "Вырезать"), .init(id: "intersect", title: "Пересечь"),
        ], selected: "add"))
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
        let mode = try row(model, "body1", "mode")
        #expect(model.commit("вырезать", row: mode) == .applied(warnings: []))
        #expect(stored(model, "body1", "mode") == .choice("cut"))
        #expect(model.commit("Пересечение", row: mode) == .applied(warnings: []))
        #expect(stored(model, "body1", "mode") == .choice("intersect"))
        #expect(model.commit("пирамида", row: mode) == .rejected("Допустимые варианты: добавить, вырезать, пересечь"))
        #expect(model.set(.choice("add"), row: mode) == .applied(warnings: []))
    }

    @Test func levelFiltersRows() {
        let model = model()
        let novice = ["radius", "mode", "blend", "x", "y", "z", "rx", "ry", "rz", "mirror"]
        #expect(model.rows(for: "body1", level: .novice).map(\.key.raw) == novice)
        let engineer = ["scale", "shell", "round", "arrayCount", "arraySpacing", "heat", "conductivity"]
        #expect(Set(model.rows(for: "body1", level: .expert).map(\.key.raw)) == Set(novice + engineer))
        #expect(model.rows(for: "ghost", level: .expert).isEmpty)
    }

    @Test func formulaCommitBinds() throws {
        let model = model()
        #expect(model.commit("= radius * 2 + 10 cm", row: try row(model, "body1", "x")) == .applied(warnings: []))
        #expect(stored(model, "body1", "x") == .number(1.1))
        let x = try row(model, "body1", "x")
        #expect(x.formula == "radius * 2 + 10 cm" && x.editText == "= radius * 2 + 10 cm")
        #expect(model.commit("0,3", row: x) == .applied(warnings: []))
        #expect(try row(model, "body1", "x").formula == nil)
    }

    @Test func formulaErrorsReadAsRussian() throws {
        let model = model()
        let x = try row(model, "body1", "x")
        #expect(model.commit("= хорда * 2", row: x) == .rejected("Нет параметра «хорда»"))
        #expect(model.commit("= radius *", row: x) == .rejected("Формула обрывается"))
        #expect(model.commit("= radius * radius", row: x) == .rejected("Не та размерность: нужна длина, вышла площадь"))
        #expect(model.store.journal.isEmpty)
    }

    @Test func customParameterRow() throws {
        let model = model()
        #expect(model.addParameter(name: "хорда", unit: "mm", value: "250", to: "body1") == .applied(warnings: []))
        let chord = try row(model, "body1", "хорда")
        #expect(chord.group == InspectorModel.customGroup && chord.isCustom && chord.valueText == "250 мм")
        #expect(model.commit("= хорда * 2", row: try row(model, "body1", "radius")) == .applied(warnings: []))
        #expect(stored(model, "body1", "radius") == .number(0.5))
        #expect(model.addParameter(name: "хорда", unit: "m", value: "1", to: "body1") == .rejected("Параметр с таким именем уже есть"))
        #expect(model.addParameter(name: "2x", unit: "m", value: "1", to: "body1") == .rejected("Имя: буквы, цифры и _, первой идёт буква"))
        #expect(model.removeParameter(chord) == .rejected("Нет параметра «хорда»"))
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

    @Test func wordsAreTypedAndTheAppsWordsAreNot() throws {
        var registry = ComponentRegistry()
        try registry.register(
            ComponentSpec(
                kind: "thing", names: [.ru: "Штука"],
                parameters: [
                    ParameterSpec(key: "source", domain: .words, defaultValue: .text(""), names: [.ru: ["источник"]]),
                    ParameterSpec(key: "file", domain: .text, defaultValue: .text(""), names: [.ru: ["файл"]]),
                ]))
        var graph = ModelGraph()
        graph = try graph.applying(.add(Component(id: "t", kind: "thing", name: "T")), registry: registry).graph
        let model = InspectorModel(store: ProjectStore(registry: registry, graph: graph))

        let source = try row(model, "t", "source")
        #expect(source.control == .text(unit: ""))
        #expect(model.commit("  паспорт поставщика ", row: source) == .applied(warnings: []))
        #expect(stored(model, "t", "source") == .text("паспорт поставщика"))
        #expect(try row(model, "t", "source").valueText == "паспорт поставщика")
        let file = try row(model, "t", "file")
        #expect(file.control == .label && model.commit("x.stl", row: file) == .rejected("Это меняется импортом"))
    }
}
