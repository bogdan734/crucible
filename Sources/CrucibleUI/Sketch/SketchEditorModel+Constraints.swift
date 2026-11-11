import CrucibleCAD
import Foundation
import simd

extension SketchEditorModel {
    /// A constraint the picks allow, with its number measured from the sketch as it is drawn.
    public struct ConstraintOption: Identifiable, Equatable, Sendable {
        public let title: String
        let constraint: CADSketch.Constraint
        public var id: String { title }
    }

    public enum Trouble: Sendable { case conflicting, redundant }

    /// One constraint of the draft, for the list.
    public struct ConstraintRow: Identifiable, Equatable, Sendable {
        public let index: Int
        public let title: String
        /// What it holds: "линия 1", "начало линии 2 — центр круга 1".
        public let subject: String
        /// The dimension as it is typed, in millimetres; nil for a constraint that has no number.
        public let number: String?
        public let trouble: Trouble?
        public var id: Int { index }
    }

    /// A circle and an arc are both round: they have a radius and they touch.
    private enum Role { case line, round, point }

    private func role(of ref: CADSketch.Ref) -> Role? {
        if ref.point != 0 { return .point }
        guard sketch.elements.indices.contains(ref.element) else { return nil }
        return sketch.elements[ref.element].kind == .line ? .line : .round
    }

    /// Whether `ref` is the start or the end of a line or an arc, where a curve can run on into the next.
    private func isEnd(_ ref: CADSketch.Ref) -> Bool {
        (ref.point == 1 || ref.point == 2) && sketch.elements.indices.contains(ref.element)
    }

    /// What can be put on the picks: a line is made horizontal, vertical or given a length; a circle or an arc a radius or a
    /// diameter; two lines are made parallel, square or equal; a round and a line, or two rounds, touch; two points are joined,
    /// lined up or given the distance between them, and two ends of which one is an arc's run on into each other. A dimension
    /// takes the number the sketch has now.
    public var options: [ConstraintOption] {
        let roles = selection.compactMap(role(of:))
        guard roles.count == selection.count else { return [] }
        let shown = geometry
        func relation(_ kind: CADSketch.Constraint.Kind, _ first: CADSketch.Ref, _ second: CADSketch.Ref? = nil) -> ConstraintOption? {
            let constraint = CADSketch.Constraint(kind, first, second)
            return ConstraintOption(title: Self.title(of: constraint), constraint: constraint)
        }
        // A dimension takes the number measured; one that measures nothing is no dimension.
        func dimension(_ kind: CADSketch.Constraint.Kind, _ first: CADSketch.Ref, _ second: CADSketch.Ref? = nil, value measured: Double?) -> ConstraintOption? {
            guard let measured, abs(measured) >= 1e-3 else { return nil }
            let constraint = CADSketch.Constraint(kind, first, second, value: .number(Self.rounded(measured)))
            return ConstraintOption(title: Self.title(of: constraint), constraint: constraint)
        }
        switch roles {
        case [.line]:
            let line = selection[0]
            return [relation(.horizontal, line), relation(.vertical, line), dimension(.distance, line, value: shown.length(ofLine: line.element))].compactMap { $0 }
        case [.round]:
            let radius = shown.radius(of: selection[0].element)
            return [dimension(.radius, selection[0], value: radius), dimension(.diameter, selection[0], value: radius.map { 2 * $0 })].compactMap { $0 }
        case [.line, .line]:
            return [CADSketch.Constraint.Kind.parallel, .perpendicular, .equal].compactMap { relation($0, selection[0], selection[1]) }
        case [.round, .round]:
            return [CADSketch.Constraint.Kind.equal, .tangent].compactMap { relation($0, selection[0], selection[1]) }
        case [.line, .round], [.round, .line]:
            return [relation(.tangent, selection[0], selection[1])].compactMap { $0 }
        case [.point]:
            // One point: put it on the origin, or give its distance from the origin.
            guard selection[0] != SketchGeometry.origin, let at = shown.position(of: selection[0]) else { return [] }
            return [
                relation(.coincident, selection[0], SketchGeometry.origin), dimension(.distanceX, selection[0], value: at.x),
                dimension(.distanceY, selection[0], value: at.y),
            ].compactMap { $0 }
        case [.point, .point]:
            guard selection[0] != selection[1], let a = shown.position(of: selection[0]), let b = shown.position(of: selection[1]) else { return [] }
            let (first, second) = (selection[0], selection[1])
            // A distance along an axis is taken from the point at the low end to the one at the high, so that it is a plain number.
            func along(_ kind: CADSketch.Constraint.Kind, _ axis: Int) -> ConstraintOption? {
                let (from, to) = a[axis] <= b[axis] ? (first, second) : (second, first)
                return dimension(kind, from, to, value: abs(b[axis] - a[axis]))
            }
            // Two ends run on into each other where they meet and the curves share their direction there.
            let runsOn = isEnd(first) && isEnd(second) && [first, second].contains { sketch.elements[$0.element].kind == .arc }
            return [
                relation(.coincident, first, second), relation(.horizontal, first, second), relation(.vertical, first, second),
                dimension(.distance, first, second, value: simd_distance(a, b)), along(.distanceX, 0), along(.distanceY, 1),
                runsOn ? relation(.tangent, first, second) : nil,
            ].compactMap { $0 }
        default:
            return []
        }
    }

    /// Puts the constraint on the draft; what it picks stays picked, so that one more can follow.
    public func add(_ option: ConstraintOption) async {
        var edited = sketch
        edited.constraints.append(option.constraint)
        await adopt(edited)
    }

    public func removeConstraint(_ index: Int) async {
        await adopt(sketch.removingConstraint(at: index))
    }

    /// Gives a dimension the typed number (or formula over the part's numbers). False when the text is no number or the
    /// constraint has none; the solver's refusal shows in `problem`.
    @discardableResult
    public func setValue(_ text: String, ofConstraint index: Int) async -> Bool {
        guard sketch.constraints.indices.contains(index), sketch.constraints[index].value != nil,
            let value = FeatureTreeModel.value(from: text)
        else { return false }
        var edited = sketch
        edited.constraints[index].value = value
        return await adopt(edited)
    }

    public var constraintRows: [ConstraintRow] {
        sketch.constraints.enumerated().map { index, constraint in
            let trouble: Trouble? =
                solution?.conflicting.contains(index) == true ? .conflicting : solution?.redundant.contains(index) == true ? .redundant : nil
            return ConstraintRow(
                index: index, title: Self.title(of: constraint), subject: subject(of: constraint),
                number: constraint.value.map(FeatureTreeModel.text(of:)), trouble: trouble)
        }
    }

    /// What is picked, by name: "линия 1 · круг 1 · дуга 1".
    public var selectionSummary: String { selection.map(name(of:)).joined(separator: " · ") }

    /// The elements the contradicting and repeating constraints hold, for the picture to mark.
    public var troubledElements: Set<Int> {
        guard let solution else { return [] }
        let troubled = Set(solution.conflicting + solution.redundant)
        return Set(
            sketch.constraints.enumerated().filter { troubled.contains($0.offset) }
                .flatMap { [$0.element.first, $0.element.second].compactMap { $0?.element } }.filter { $0 >= 0 })
    }

    /// Where the draft stands, in a line: what the last refusal was, or what the solver says of it.
    public var summary: String {
        if let problem { return problem }
        guard let solution else { return "Решаю…" }
        if !solution.conflicting.isEmpty { return "Ограничения противоречат друг другу: \(solution.conflicting.count)" }
        if !solution.redundant.isEmpty { return "Лишние ограничения: \(solution.redundant.count)" }
        if !solution.solved { return "Решатель не справился с эскизом" }
        let freedom = solution.freedom == 0 ? "определён полностью" : "степеней свободы: \(solution.freedom)"
        return solution.closed ? "Контур замкнут · \(freedom)" : "Контур не замкнут · \(freedom)"
    }

    private static func title(of constraint: CADSketch.Constraint) -> String {
        switch constraint.kind {
        case .coincident: "Совпадение"
        case .horizontal: "Горизонтально"
        case .vertical: "Вертикально"
        case .parallel: "Параллельно"
        case .perpendicular: "Перпендикулярно"
        case .equal: "Равны"
        case .tangent: "Касание"
        case .distance: constraint.second == nil && constraint.first?.point == 0 ? "Длина" : "Расстояние"
        case .distanceX: "Расстояние по x"
        case .distanceY: "Расстояние по y"
        case .radius: "Радиус"
        case .diameter: "Диаметр"
        }
    }

    private func subject(of constraint: CADSketch.Constraint) -> String {
        var names = [constraint.first, constraint.second].compactMap { $0 }.map(name(of:))
        // A distance with one point is from the origin.
        let fromOrigin: Set<CADSketch.Constraint.Kind> = [.distance, .distanceX, .distanceY]
        if fromOrigin.contains(constraint.kind), constraint.second == nil, let first = constraint.first, first.point != 0 {
            names.insert("начало координат", at: 0)
        }
        return names.joined(separator: " — ")
    }

    /// "линия 2" is the second line, counting lines only, from 1.
    private func name(of ref: CADSketch.Ref) -> String {
        if ref == SketchGeometry.origin { return "начало координат" }
        guard sketch.elements.indices.contains(ref.element) else { return "?" }
        let kind = sketch.elements[ref.element].kind
        let number = sketch.elements[...ref.element].filter { $0.kind == kind }.count
        let (noun, of): (String, String) =
            switch kind {
            case .line: ("линия", "линии")
            case .circle: ("круг", "круга")
            case .arc: ("дуга", "дуги")
            }
        switch ref.point {
        case 0: return "\(noun) \(number)"
        case 1: return "начало \(of) \(number)"
        case 2: return "конец \(of) \(number)"
        default: return "центр \(of) \(number)"
        }
    }
}
