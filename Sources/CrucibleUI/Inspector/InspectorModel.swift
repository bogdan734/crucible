import CrucibleCore
import Foundation
import Observation

/// What the inspector shows for one component, and how typed text becomes a command.
@MainActor @Observable
public final class InspectorModel {
    public enum Control: Equatable, Sendable {
        case text(unit: String)
        case choice([Option], selected: String)
        case flag(Bool)
        /// A sketch, edited in its own editor.
        case sketch(points: Int)
    }

    public struct Option: Equatable, Sendable, Identifiable {
        public let id: String
        public let title: String
    }

    public struct Row: Identifiable, Equatable, Sendable {
        public let component: ComponentID
        public let key: ParamKey
        public let title: String
        public let group: String
        public let level: Level
        /// The value with its unit, for reading.
        public let valueText: String
        /// The value without its unit, for the text field.
        public let editText: String
        public let control: Control
        public let hint: String?
        public let doc: String?
        public var id: String { "\(component.raw).\(key.raw)" }
    }

    public enum CommitResult: Equatable, Sendable {
        case applied(warnings: [String])
        case rejected(String)
    }

    public let store: ProjectStore
    public var lang: Lang

    public init(store: ProjectStore, lang: Lang = .ru) {
        self.store = store
        self.lang = lang
    }

    private var presenter: ParameterPresenter { ParameterPresenter(lang: lang) }

    /// The parameters of `id` up to the chosen level, in the order the spec lists them.
    public func rows(for id: ComponentID, level: Level) -> [Row] {
        guard let component = store.graph.components[id], let spec = store.registry.spec(component.kind) else { return [] }
        return spec.parameters.filter { $0.level <= level }.compactMap { parameter in
            guard let value = store.graph.value(of: id, key: parameter.key, registry: store.registry) else { return nil }
            return Row(
                component: id, key: parameter.key, title: presenter.title(of: parameter), group: parameter.group,
                level: parameter.level, valueText: presenter.text(value, in: parameter.domain),
                editText: presenter.editText(value, in: parameter.domain),
                control: control(for: parameter.domain, value: value), hint: hint(for: parameter.domain),
                doc: parameter.doc[lang] ?? parameter.doc[.ru])
        }
    }

    /// Typed text for a number, an integer or a choice.
    public func commit(_ text: String, row: Row) -> CommitResult {
        guard let parameter = parameter(of: row) else { return .rejected("Параметр не найден") }
        switch parameter.domain {
        case let .number(dimension, display, _, _):
            do {
                let quantity = try UnitParser.parse(text, expecting: dimension, defaultUnit: display)
                return apply(.number(quantity.si), to: parameter, of: row)
            } catch {
                return .rejected(describe(error))
            }
        case .integer:
            guard let number = Int(text.trimmingCharacters(in: .whitespaces)) else { return .rejected("Нужно целое число") }
            return apply(.integer(number), to: parameter, of: row)
        case .choice:
            guard let id = parameter.domain.choiceID(for: text) else {
                return .rejected("Допустимые варианты: \(optionTitles(of: parameter.domain))")
            }
            return apply(.choice(id), to: parameter, of: row)
        case .flag:
            return .rejected("Этот параметр переключается кнопкой")
        case .profile:
            return .rejected("Эскиз меняется в редакторе эскиза")
        }
    }

    /// A picked option or a switched flag.
    public func set(_ value: ParamValue, row: Row) -> CommitResult {
        guard let parameter = parameter(of: row) else { return .rejected("Параметр не найден") }
        return apply(value, to: parameter, of: row)
    }

    private func parameter(of row: Row) -> ParameterSpec? {
        store.graph.components[row.component].flatMap { store.registry.spec($0.kind) }?.parameter(row.key)
    }

    private func apply(_ value: ParamValue, to parameter: ParameterSpec, of row: Row) -> CommitResult {
        do {
            let warnings = try store.apply(.set(row.component, row.key, value), origin: .user)
            return .applied(warnings: warnings.map { "Необычное значение: обычно \(presenter.rangeText($0.typical, in: parameter.domain))" })
        } catch {
            return .rejected(describe(error, parameter: parameter))
        }
    }

    private func control(for domain: ParamDomain, value: ParamValue) -> Control {
        switch domain {
        case let .number(_, display, _, _): return .text(unit: presenter.formatter.label(for: display))
        case .integer: return .text(unit: "")
        case let .choice(options):
            let selected: String
            if case .choice(let id) = value { selected = id } else { selected = "" }
            return .choice(options.map { Option(id: $0.id, title: presenter.title(of: $0)) }, selected: selected)
        case .flag:
            if case .flag(let on) = value { return .flag(on) }
            return .flag(false)
        case .profile:
            if case .points(let points) = value { return .sketch(points: points.count) }
            return .sketch(points: 0)
        }
    }

    private func hint(for domain: ParamDomain) -> String? {
        switch domain {
        case let .number(_, _, _, typical): return "обычно \(presenter.rangeText(typical, in: domain))"
        case let .integer(range): return "от \(range.lowerBound) до \(range.upperBound)"
        case .choice, .flag, .profile: return nil
        }
    }

    private func optionTitles(of domain: ParamDomain) -> String {
        guard case let .choice(options) = domain else { return "" }
        return options.map { presenter.title(of: $0).lowercased() }.joined(separator: ", ")
    }

    private func describe(_ error: UnitError) -> String {
        switch error {
        case .empty: "Введите значение"
        case .invalidNumber(let text): "Не число: «\(text)»"
        case .missingUnit: "Укажите единицу измерения"
        case .unknownUnit(let unit): "Неизвестная единица «\(unit)»"
        case .dimensionMismatch: "Эта единица не подходит к параметру"
        }
    }

    private func describe(_ error: ModelError, parameter: ParameterSpec) -> String {
        switch error {
        case .outOfRange(_, _, let allowed): "Допустимо: \(presenter.rangeText(allowed, in: parameter.domain))"
        case .outOfIntegerRange(_, _, let allowed): "Допустимо: \(allowed.lowerBound)–\(allowed.upperBound)"
        case .unknownChoice: "Допустимые варианты: \(optionTitles(of: parameter.domain))"
        case .typeMismatch: "Значение не подходит этому параметру"
        default: "\(error)"
        }
    }
}
