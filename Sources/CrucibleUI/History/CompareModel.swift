import CrucibleCore

/// Two runs side by side: their numbers with the change from A to B, and every parameter that differs between
/// the models they ran.
struct CompareModel: Equatable {
    struct Metric: Identifiable, Equatable {
        let id: String
        let title: String
        let a: String
        let b: String
        /// From A to B, in percent when both are numbers of the same sign.
        let change: String
    }

    struct Change: Identifiable, Equatable {
        let component: String
        let parameter: String
        let a: String
        let b: String
        var id: String { "\(component).\(parameter)" }
    }

    let metrics: [Metric]
    let changes: [Change]

    private static let shown: [(key: String, title: String, dimension: Dimension)] = [
        ("cd", "Cd", .dimensionless), ("cl", "Cl", .dimensionless), ("cs", "Cs", .dimensionless),
        ("drag", "Сопротивление", .force), ("lift", "Подъёмная сила", .force), ("frontalArea", "Лобовая площадь", .area),
        ("cellSize", "Ячейка", .length), ("cells", "Ячеек", .dimensionless),
    ]

    init(a: RunRecord, b: RunRecord, registry: ComponentRegistry, lang: Lang = .ru) {
        let presenter = ParameterPresenter(lang: lang)
        metrics = Self.shown.compactMap { key, title, dimension in
            guard let first = a.result.metrics[key], let second = b.result.metrics[key] else { return nil }
            func text(_ value: Measured) -> String {
                presenter.formatter.string(Quantity(si: value.value, dimension: dimension), in: value.unit, digits: 3)
            }
            let change: String
            if first.value != 0, first.value.sign == second.value.sign {
                let percent = (second.value / first.value - 1) * 100
                let digits = presenter.formatter.value(Quantity(si: abs(percent), dimension: .dimensionless), in: "1", digits: 2)
                change = percent == 0 ? "0 %" : (percent > 0 ? "+" : "−") + digits + " %"
            } else {
                change = "—"
            }
            return Metric(id: key, title: title, a: text(first), b: text(second), change: change)
        }
        changes = Self.differences(a.model, b.model, registry: registry, presenter: presenter)
    }

    private static func differences(
        _ a: ModelGraph, _ b: ModelGraph, registry: ComponentRegistry, presenter: ParameterPresenter
    ) -> [Change] {
        var changes: [Change] = []
        for id in Set(a.components.keys).union(b.components.keys).sorted() {
            switch (a.components[id], b.components[id]) {
            case let (old?, nil):
                changes.append(Change(component: old.name, parameter: "деталь", a: "есть", b: "убрана"))
            case let (nil, new?):
                changes.append(Change(component: new.name, parameter: "деталь", a: "нет", b: "добавлена"))
            case let (old?, new?):
                if old.kind != new.kind {
                    changes.append(Change(component: new.name, parameter: "вид", a: old.kind, b: new.kind))
                    continue
                }
                for key in Set(old.values.keys).union(new.values.keys).sorted() {
                    guard let spec = b.parameter(key, of: new, registry: registry) ?? a.parameter(key, of: old, registry: registry)
                    else { continue }
                    let before = a.value(of: id, key: key, registry: registry)
                    let after = b.value(of: id, key: key, registry: registry)
                    guard before != after else { continue }
                    changes.append(Change(
                        component: new.name, parameter: presenter.title(of: spec),
                        a: before.map { presenter.text($0, in: spec.domain) } ?? "—",
                        b: after.map { presenter.text($0, in: spec.domain) } ?? "—"))
                }
            case (nil, nil):
                continue
            }
        }
        return changes
    }
}
