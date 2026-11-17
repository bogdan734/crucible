import CrucibleCAD
import CrucibleCore
import CrucibleGeometry
import Foundation
import Observation

/// What the inspector shows of a CAD part's steps, and how a typed number, a removal or a move becomes an edit. Each edit goes
/// through `CADPartBuilder.apply`: the part is built with it first, so a number FreeCAD cannot build is refused and the part
/// stays as it was, and an edit that is made is one undo step.
@MainActor @Observable
public final class FeatureTreeModel {
    /// A number a step is edited by: a member of the step, or a dimension of its sketch.
    public enum Field: Hashable, Sendable {
        case size(Int), at(Int)
        case radius, height, distance, angle
        /// The radius of the counterbore or the countersink of a hole.
        case headRadius
        /// How far the sketch plane stands from the origin.
        case offset
        /// The number of the sketch's constraint at this index (a length, a distance, a radius or a diameter).
        case dimension(Int)
        /// How many copies an array makes.
        case count
        /// The move from one copy of a linear array to the next along x, y or z.
        case step(Int)
        /// How far the plane of the loft's section at this index stands from the origin.
        case sectionOffset(Int)
        /// The number of the constraint at the second index of the loft's section at the first (a length, a radius, a diameter).
        case sectionDimension(Int, Int)
        /// One coordinate (x, y or z, as 0, 1 or 2) of the sweep's path point at the first index.
        case pathPoint(Int, Int)
        /// One coordinate (x, y or z, as 0, 1 or 2) of corner 0 or 1 of the box a fillet or a chamfer is limited to.
        case within(Int, Int)
        /// How many degrees the walls of a pad or a pocket lean.
        case taper
        /// The module of a gear.
        case module
        /// How tall the capitals of a text step are.
        case capHeight
        /// How long a bolt is under its head, or a key.
        case length
        /// The diameter of the shaft a key is for.
        case shaft
        /// The thickness of the wire of a spring.
        case wire
        /// How many times the wire of a spring goes round its axis.
        case turns
        /// One coordinate (x, y or z, as 0, 1 or 2) of the start (0) or the end (1) of the line a flange bends along.
        case line(Int, Int)
    }

    public struct Number: Equatable, Sendable, Identifiable {
        public let field: Field
        public let label: String
        /// As it is typed: a plain number in millimetres or degrees, or a formula over the part's own numbers.
        public let text: String
        public var id: Field { field }
    }

    public struct Row: Identifiable, Equatable, Sendable {
        /// The id of the step.
        public let id: String
        public let kind: CADFeature.Kind
        public let title: String
        public let summary: String
        /// The steps this one builds on.
        public let uses: [String]
        public let isResult: Bool
        /// False for a step another builds on and for the named result: removing it would leave the part without something it needs.
        public let canRemove: Bool
        public let numbers: [Number]
        /// True for a step that is drawn: the sketch editor can open it.
        public let hasSketch: Bool
        /// The words of a text step, which are changed as typed and are no number; nil for any other step.
        public let words: String?
        /// The size of the thread of a bolt, a nut or a washer, or of a hole that has one, typed as it is named ("M8"); nil for any
        /// other step.
        public let thread: String?
        /// The number of a bearing ("6204"), typed; nil for any other step.
        public let designation: String?
        /// The head of a bolt, "hex" or "socket", typed; nil for any other step.
        public let head: String?
    }

    public enum Outcome: Equatable, Sendable {
        /// The part is built with the change; its volume in cubic metres.
        case applied(volume: Double)
        case rejected(String)
    }

    private let store: ProjectStore
    private let builder: CADPartBuilder?
    /// True while a part is rebuilt for an edit.
    public private(set) var busy = false
    /// Why the parts the project had when it was opened could not all be built, or nil.
    public private(set) var problem: String?

    /// `builder` is nil where FreeCAD is not installed, and then the steps can be read and nothing can be changed.
    public init(store: ProjectStore, builder: CADPartBuilder?) {
        self.store = store
        self.builder = builder
    }

    /// The steps of `part` in the order they run; none when `part` is not a CAD part.
    public func rows(of part: ComponentID) -> [Row] {
        guard let component = store.graph.components[part], let recipe = try? CADPart.recipe(of: component) else { return [] }
        let result = recipe.result ?? recipe.features.last?.id
        return recipe.features.map { feature in
            Row(
                id: feature.id, kind: feature.kind, title: Self.title(of: feature.kind), summary: Self.summary(of: feature),
                uses: [feature.base, feature.tool].compactMap { $0 }, isResult: feature.id == result,
                canRemove: recipe.result != feature.id && !recipe.features.contains { $0.base == feature.id || $0.tool == feature.id },
                numbers: Self.numbers(of: feature), hasSketch: feature.sketch != nil, words: feature.kind == .text ? feature.text ?? "" : nil,
                thread: feature.kind == .hole ? feature.thread : Self.fasteners.contains(feature.kind) ? feature.thread ?? "" : nil,
                designation: feature.kind == .bearing ? feature.designation ?? "" : nil, head: feature.kind == .bolt ? feature.head ?? "hex" : nil)
        }
    }

    /// False where FreeCAD is not installed: sketches can be read there and not drawn.
    public var canDraw: Bool { builder != nil }

    /// The sketch of a step to draw on, and what solves a draft of it with the part's numbers; nil for a step that has no sketch,
    /// and where FreeCAD is not installed.
    public func sketchSource(of feature: String, in part: ComponentID) -> (sketch: CADSketch, solver: SketchEditorModel.Solver)? {
        guard let builder, let sketch = step(feature, of: part)?.sketch else { return nil }
        let store = self.store
        return (sketch, { draft in try await builder.solve(draft, of: part, in: store.graph, registry: store.registry) })
    }

    /// Puts a drawn sketch in its step: built with it first, so a sketch the part cannot be built with is refused.
    public func edit(sketch: CADSketch, of feature: String, in part: ComponentID) async -> Outcome {
        guard var changed = step(feature, of: part) else { return .rejected(CADMessage.describe(CADPartError.unknownFeature(feature))) }
        changed.sketch = sketch
        return await perform(on: part) { _ in .editFeature(changed) }
    }

    /// Puts other words in a text step: built with them first, so words the font cannot draw are refused.
    public func edit(words: String, of feature: String, in part: ComponentID) async -> Outcome {
        await retype(feature, of: [.text], called: "текст", in: part) { $0.text = words }
    }

    /// Puts another size in a bolt, a nut, a washer or a hole with a thread: built with it first, so a size that is not made is
    /// refused with the ones that are.
    public func edit(thread: String, of feature: String, in part: ComponentID) async -> Outcome {
        await retype(feature, of: Self.fasteners + [.hole], called: "болт, гайка, шайба или отверстие", in: part) { $0.thread = thread }
    }

    /// Puts another number in a bearing: built with it first, so a number that is not made is refused with the ones that are.
    public func edit(designation: String, of feature: String, in part: ComponentID) async -> Outcome {
        await retype(feature, of: [.bearing], called: "подшипник", in: part) { $0.designation = designation }
    }

    /// Puts another head on a bolt, "hex" or "socket": built with it first, so any other word is refused.
    public func edit(head: String, of feature: String, in part: ComponentID) async -> Outcome {
        await retype(feature, of: [.bolt], called: "болт", in: part) { $0.head = head }
    }

    private static let fasteners: [CADFeature.Kind] = [.bolt, .nut, .washer]

    /// What a hole with a thread is, in words: the tap drill, or a clearance hole of the series.
    private static func drilled(by fit: String?) -> String {
        fit == nil || fit == "tap" ? "под резьбу" : "под болт, зазор \(fit ?? "")"
    }

    /// A step of one of `kinds` with something typed in it changed, built before it is kept.
    private func retype(
        _ feature: String, of kinds: [CADFeature.Kind], called name: String, in part: ComponentID, change: (inout CADFeature) -> Void
    ) async -> Outcome {
        guard var changed = step(feature, of: part) else { return .rejected(CADMessage.describe(CADPartError.unknownFeature(feature))) }
        guard kinds.contains(changed.kind) else { return .rejected("Шаг «\(feature)» — не \(name)") }
        change(&changed)
        return await perform(on: part) { _ in .editFeature(changed) }
    }

    private func step(_ feature: String, of part: ComponentID) -> CADFeature? {
        store.graph.components[part].flatMap { try? CADPart.recipe(of: $0) }?.features.first { $0.id == feature }
    }

    /// Builds the parts the project has no mesh for yet, as after it is opened; what fails is kept in `problem`.
    public func buildAll() async {
        guard let builder else {
            problem = CADMessage.noEngine
            return
        }
        do {
            try await builder.buildMissing(in: store)
            problem = nil
        } catch {
            problem = CADMessage.describe(error)
        }
    }

    /// Sets one number of a step to typed text.
    public func edit(_ field: Field, of feature: String, to text: String, in part: ComponentID) async -> Outcome {
        guard let value = Self.value(from: text) else { return .rejected("Введите значение") }
        guard let step = store.graph.components[part].flatMap({ try? CADPart.recipe(of: $0) })?.features.first(where: { $0.id == feature }) else {
            return .rejected(CADMessage.describe(CADPartError.unknownFeature(feature)))
        }
        guard let changed = Self.setting(field, of: step, to: value) else { return .rejected("У шага «\(feature)» нет такого числа") }
        return await perform(on: part) { _ in .editFeature(changed) }
    }

    public func remove(_ feature: String, in part: ComponentID) async -> Outcome {
        await perform(on: part) { _ in .removeFeature(feature) }
    }

    /// Moves a step to `position` (0 is first).
    public func move(_ feature: String, to position: Int, in part: ComponentID) async -> Outcome {
        await perform(on: part) { _ in .reorderFeature(feature, to: position) }
    }

    /// Adds the steps of `addition` after the last one, fitted to the solid as it stands and built on its result.
    public func add(_ addition: FeatureAddition, to part: ComponentID) async -> Outcome {
        await perform(on: part) { builder in
            guard let component = store.graph.components[part] else { throw CADPartError.notACADPart(part) }
            let recipe = try CADPart.recipe(of: component)
            // The part is built already, so this costs nothing but the lookup.
            let solid = try await builder.build(part, in: store.graph, registry: store.registry)
            return .append(addition.features(for: recipe, in: solid.bounds))
        }
    }

    /// What the mass lines under the steps depend on: the part as it is built, and its material. Nil while its numbers do not
    /// evaluate.
    public func massKey(of part: ComponentID) -> String? {
        guard let key = ShapeKinds.cadPartKey(of: part, in: store.graph, registry: store.registry) else { return nil }
        return "\(key)|\(store.graph.components[part].flatMap { (try? CADPart.material(of: $0, in: store.graph, registry: store.registry)) ?? nil }?.name ?? "none")"
    }

    /// Where the mass of the part is and, with its material, how much there is and how it resists turning. The part is built
    /// already, so this costs nothing but the lookup; one that does not build says so in the tree, not here, and has no lines.
    public func massLines(of part: ComponentID) async -> [String] {
        guard let builder, let component = store.graph.components[part] else { return [] }
        guard let solid = try? await builder.build(part, in: store.graph, registry: store.registry) else { return [] }
        return MassSummary.lines(of: solid, material: (try? CADPart.material(of: component, in: store.graph, registry: store.registry)) ?? nil)
    }

    /// One edit at a time: two that started from the same recipe would let the second undo the first. `edit` is worked out
    /// inside that turn, since it may need the part built.
    private func perform(on part: ComponentID, _ edit: (CADPartBuilder) async throws -> CADPartEdit) async -> Outcome {
        guard let builder else { return .rejected(CADMessage.noEngine) }
        guard !busy else { return .rejected("Деталь ещё пересобирается") }
        busy = true
        defer { busy = false }
        do {
            let command = try CADPart.command(try await edit(builder), on: part, in: store.graph)
            return .applied(volume: try await builder.apply(command, to: part, in: store, origin: .user).volume)
        } catch {
            return .rejected(CADMessage.describe(error))
        }
    }

    /// A number as typed, or a formula; a comma is a decimal point, and a leading `=` marks a formula as in the inspector.
    public static func value(from text: String) -> CADValue? {
        var typed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed.hasPrefix("=") { typed = String(typed.dropFirst()).trimmingCharacters(in: .whitespaces) }
        guard !typed.isEmpty else { return nil }
        let dotted = typed.replacingOccurrences(of: ",", with: ".")
        if let number = Double(dotted), number.isFinite { return .number(number) }
        return .formula(dotted)
    }

    /// The step with one of its numbers replaced; nil when the step has no such number.
    private static func setting(_ field: Field, of feature: CADFeature, to value: CADValue) -> CADFeature? {
        let feature = filled(feature)
        var changed = feature
        switch field {
        case .size(let index):
            guard var size = feature.size, size.indices.contains(index) else { return nil }
            size[index] = value
            changed.size = size
        case .at(let index):
            guard var at = feature.at, at.indices.contains(index) else { return nil }
            at[index] = value
            changed.at = at
        case .radius:
            guard feature.radius != nil else { return nil }
            changed.radius = value
        case .height:
            guard feature.height != nil else { return nil }
            changed.height = value
        case .distance:
            guard feature.distance != nil else { return nil }
            changed.distance = value
        case .headRadius:
            guard feature.headRadius != nil else { return nil }
            changed.headRadius = value
        case .angle:
            guard feature.angle != nil else { return nil }
            changed.angle = value
        case .offset:
            guard var sketch = feature.sketch else { return nil }
            sketch.offset = value
            changed.sketch = sketch
        case .dimension(let index):
            guard var sketch = feature.sketch, sketch.constraints.indices.contains(index), sketch.constraints[index].value != nil else { return nil }
            sketch.constraints[index].value = value
            changed.sketch = sketch
        case .count:
            guard feature.count != nil else { return nil }
            changed.count = value
        case .step(let index):
            guard var step = feature.step, step.indices.contains(index) else { return nil }
            step[index] = value
            changed.step = step
        case .sectionOffset(let number):
            guard var sections = feature.sections, sections.indices.contains(number) else { return nil }
            sections[number].offset = value
            changed.sections = sections
        case .sectionDimension(let number, let index):
            guard var sections = feature.sections, sections.indices.contains(number), sections[number].constraints.indices.contains(index),
                sections[number].constraints[index].value != nil
            else { return nil }
            sections[number].constraints[index].value = value
            changed.sections = sections
        case .pathPoint(let point, let axis):
            guard var path = feature.path, path.indices.contains(point), path[point].indices.contains(axis) else { return nil }
            path[point][axis] = value
            changed.path = path
        case .within(let corner, let axis):
            guard var box = feature.within, box.indices.contains(corner), box[corner].indices.contains(axis) else { return nil }
            box[corner][axis] = value
            changed.within = box
        case .taper:
            guard feature.taper != nil else { return nil }
            changed.taper = value
        case .module:
            guard feature.module != nil else { return nil }
            changed.module = value
        case .capHeight:
            guard feature.capHeight != nil else { return nil }
            changed.capHeight = value
        case .length:
            guard feature.length != nil else { return nil }
            changed.length = value
        case .shaft:
            guard feature.shaft != nil else { return nil }
            changed.shaft = value
        case .wire:
            guard feature.wire != nil else { return nil }
            changed.wire = value
        case .turns:
            guard feature.turns != nil else { return nil }
            changed.turns = value
        case .line(let end, let axis):
            guard let line = [feature.from, feature.to][safe: end], var point = line, point.indices.contains(axis) else { return nil }
            point[axis] = value
            if end == 0 { changed.from = point } else { changed.to = point }
        }
        return changed
    }

    /// A circular array, a mirror or a flange with what it leaves out written in, so that it can be changed: the axis or the plane
    /// through the origin, a full circle for the array, a right angle for the flange.
    private static func filled(_ feature: CADFeature) -> CADFeature {
        var filled = feature
        switch feature.kind {
        case .circularArray:
            filled.at = feature.at ?? [0, 0, 0]
            filled.angle = feature.angle ?? 360
        case .flange:
            filled.angle = feature.angle ?? 90
        case .gear:
            filled.angle = feature.angle ?? 20
        case .text, .bolt, .nut, .washer, .key, .bearing, .spring:
            filled.at = feature.at ?? [0, 0, 0]
        case .mirror, .rotate:
            filled.at = feature.at ?? [0, 0, 0]
        default:
            break
        }
        return filled
    }

    private static func numbers(of feature: CADFeature) -> [Number] {
        let feature = filled(feature)
        var found: [Number] = []
        func add(_ field: Field, _ label: String, _ value: CADValue?) {
            if let value { found.append(Number(field: field, label: label, text: text(of: value))) }
        }
        switch feature.kind {
        case .box:
            for (index, label) in ["длина", "ширина", "высота"].enumerated() { add(.size(index), label, feature.size?[safe: index]) }
            addPosition(of: feature, to: add)
        case .cylinder:
            add(.radius, "радиус", feature.radius)
            add(.height, "высота", feature.height)
            addPosition(of: feature, to: add)
        case .sphere:
            add(.radius, "радиус", feature.radius)
            addPosition(of: feature, label: "центр", to: add)
        case .spring:
            add(.radius, "наружный радиус", feature.radius)
            add(.wire, "диаметр проволоки", feature.wire)
            add(.height, "высота", feature.height)
            add(.turns, "число витков", feature.turns)
            addPosition(of: feature, to: add)
        case .gear:
            add(.module, "модуль", feature.module)
            add(.count, "число зубьев", feature.count)
            add(.height, "толщина", feature.height)
            add(.angle, "угол зацепления", feature.angle)
            add(.radius, "радиус отверстия", feature.radius)
            addPosition(of: feature, to: add)
        case .text:
            add(.capHeight, "высота букв", feature.capHeight)
            add(.height, "толщина", feature.height)
            addPosition(of: feature, to: add)
        case .bolt:
            add(.length, "длина под головкой", feature.length)
            addPosition(of: feature, to: add)
        case .nut, .washer, .bearing:
            addPosition(of: feature, to: add)
        case .key:
            add(.shaft, "диаметр вала", feature.shaft)
            add(.length, "длина", feature.length)
            addPosition(of: feature, to: add)
        case .pad:
            add(.distance, "высота", feature.distance)
            add(.taper, "уклон", feature.taper)
        case .pocket:
            add(.distance, "глубина", feature.distance)
            add(.taper, "уклон", feature.taper)
        case .revolve: add(.angle, "угол", feature.angle)
        case .fillet:
            add(.radius, "радиус", feature.radius)
            addBox(of: feature, to: add)
        case .chamfer:
            add(.distance, "размер фаски", feature.distance)
            addBox(of: feature, to: add)
        case .linearArray:
            add(.count, "число копий", feature.count)
            for (index, axis) in ["x", "y", "z"].enumerated() { add(.step(index), "шаг \(axis)", feature.step?[safe: index]) }
        case .circularArray:
            add(.count, "число копий", feature.count)
            add(.angle, "угол", feature.angle)
            addPosition(of: feature, label: "ось через", to: add)
        case .shell: add(.distance, "толщина стенки", feature.distance)
        case .mirror: addPosition(of: feature, label: "плоскость через", to: add)
        case .move:
            for (index, axis) in ["x", "y", "z"].enumerated() { add(.step(index), "сдвиг \(axis)", feature.step?[safe: index]) }
        case .rotate:
            add(.angle, "угол", feature.angle)
            addPosition(of: feature, label: "ось через", to: add)
        case .flange:
            add(.height, "высота стенки", feature.height)
            add(.radius, "радиус изгиба", feature.radius)
            add(.angle, "угол", feature.angle)
            for (end, point) in [feature.from, feature.to].enumerated() {
                for (axis, name) in ["x", "y", "z"].enumerated() {
                    add(.line(end, axis), "линия · \(end == 0 ? "начало" : "конец") · \(name)", point?[safe: axis])
                }
            }
        case .hole:
            add(.radius, "радиус", feature.radius)
            add(.distance, "глубина", feature.distance)
            addPosition(of: feature, to: add)
            add(.headRadius, "радиус головки", feature.headRadius)
            add(.height, "глубина цековки", feature.height)
            add(.angle, "угол зенковки", feature.angle)
        case .sweep:
            add(.radius, "радиус изгиба", feature.radius)
            for (point, coordinates) in (feature.path ?? []).enumerated() {
                for (axis, name) in ["x", "y", "z"].enumerated() { add(.pathPoint(point, axis), "точка \(point + 1) · \(name)", coordinates[safe: axis]) }
            }
        case .cut, .union, .common, .import, .loft: break
        }
        if let sketch = feature.sketch { addSketch(sketch, offset: .offset, dimension: { .dimension($0) }, to: add) }
        for (number, section) in (feature.sections ?? []).enumerated() {
            addSketch(
                section, prefix: "сечение \(number + 1) · ", offset: .sectionOffset(number), dimension: { .sectionDimension(number, $0) }, to: add)
        }
        return found
    }

    /// The numbers of a sketch: how far its plane stands from the origin, and each of its dimensions.
    private static func addSketch(
        _ sketch: CADSketch, prefix: String = "", offset: Field, dimension: (Int) -> Field, to add: (Field, String, CADValue?) -> Void
    ) {
        add(offset, prefix + "сдвиг плоскости", sketch.offset)
        let dimensions = sketch.constraints.enumerated().compactMap { index, constraint in
            constraint.value.map { (index, Self.label(of: constraint.kind), $0) }
        }
        var counted: [String: Int] = [:]
        for (index, label, value) in dimensions {
            // Several of one kind are told apart by their order: "длина 1", "длина 2".
            let nth = counted[label, default: 0] + 1
            counted[label] = nth
            add(dimension(index), prefix + (dimensions.filter { $0.1 == label }.count > 1 ? "\(label) \(nth)" : label), value)
        }
    }

    /// The corners of the box a fillet or a chamfer is limited to.
    private static func addBox(of feature: CADFeature, to add: (Field, String, CADValue?) -> Void) {
        for (corner, coordinates) in (feature.within ?? []).enumerated() {
            for (axis, name) in ["x", "y", "z"].enumerated() { add(.within(corner, axis), "рамка · угол \(corner + 1) · \(name)", coordinates[safe: axis]) }
        }
    }

    private static func addPosition(of feature: CADFeature, label: String = "положение", to add: (Field, String, CADValue?) -> Void) {
        for (index, axis) in ["x", "y", "z"].enumerated() { add(.at(index), "\(label) \(axis)", feature.at?[safe: index]) }
    }

    private static func label(of kind: CADSketch.Constraint.Kind) -> String {
        switch kind {
        case .distanceX: "расстояние по x"
        case .distanceY: "расстояние по y"
        case .radius: "радиус"
        case .diameter: "диаметр"
        default: "длина"
        }
    }

    static func title(of kind: CADFeature.Kind) -> String {
        switch kind {
        case .box: "Ящик"
        case .cylinder: "Цилиндр"
        case .sphere: "Шар"
        case .spring: "Пружина"
        case .gear: "Шестерня"
        case .text: "Текст"
        case .bolt: "Болт"
        case .nut: "Гайка"
        case .washer: "Шайба"
        case .key: "Шпонка"
        case .bearing: "Подшипник"
        case .cut: "Вычитание"
        case .union: "Объединение"
        case .common: "Пересечение"
        case .pad: "Выдавливание"
        case .pocket: "Вырез"
        case .revolve: "Вращение"
        case .fillet: "Скругление"
        case .chamfer: "Фаска"
        case .import: "Импорт STEP"
        case .linearArray: "Линейный массив"
        case .circularArray: "Круговой массив"
        case .shell: "Оболочка"
        case .mirror: "Зеркало"
        case .move: "Перемещение"
        case .rotate: "Поворот"
        case .flange: "Отгибка"
        case .hole: "Отверстие"
        case .loft: "По сечениям"
        case .sweep: "По траектории"
        }
    }

    static func summary(of feature: CADFeature) -> String {
        func shown(_ value: CADValue?) -> String { value.map(text(of:)) ?? "?" }
        let base = feature.base ?? "?", tool = feature.tool ?? "?"
        let sketch = feature.sketch.map { "эскиз на \($0.plane.rawValue.uppercased())" } ?? "эскиз"
        switch feature.kind {
        case .box: return (feature.size ?? []).map(text(of:)).joined(separator: " × ") + " мм"
        case .cylinder: return "радиус \(shown(feature.radius)) · высота \(shown(feature.height)) мм"
        case .sphere: return "радиус \(shown(feature.radius)) мм"
        case .spring:
            return "радиус \(shown(feature.radius)) · проволока \(shown(feature.wire)) · высота \(shown(feature.height)) мм · \(shown(feature.turns)) витков"
        case .gear:
            let bore = feature.radius.map { ", отверстие радиус \(text(of: $0)) мм" } ?? ""
            return "модуль \(shown(feature.module)) · \(shown(feature.count)) зубьев · толщина \(shown(feature.height)) мм\(bore)"
        case .text: return "«\(feature.text ?? "")», буквы \(shown(feature.capHeight)) мм · толщина \(shown(feature.height)) мм"
        case .bolt: return "\(feature.thread ?? "?") × \(shown(feature.length)) мм"
        case .nut, .washer: return feature.thread ?? "?"
        case .key: return "для вала \(shown(feature.shaft)) мм × \(shown(feature.length)) мм"
        case .bearing: return feature.designation ?? "?"
        case .cut: return "«\(base)» минус «\(tool)»"
        case .union: return "«\(base)» + «\(tool)»"
        case .common: return "«\(base)» ∩ «\(tool)»"
        case .pad: return "\(sketch), на \(shown(feature.distance)) мм\(leaning(feature))" + (feature.base.map { ", к «\($0)»" } ?? "")
        case .pocket: return "\(sketch), на \(shown(feature.distance)) мм\(leaning(feature)) из «\(base)»"
        case .revolve:
            return "\(sketch), на \(shown(feature.angle))° вокруг \(feature.axis ?? "x")" + (feature.base.map { ", к «\($0)»" } ?? "")
        case .fillet: return "«\(base)», радиус \(shown(feature.radius)) мм, рёбра: \(edges(of: feature))"
        case .chamfer: return "«\(base)», фаска \(shown(feature.distance)) мм, рёбра: \(edges(of: feature))"
        case .import: return "тело из файла STEP"
        case .linearArray:
            return "«\(base)» × \(shown(feature.count)), шаг \((feature.step ?? []).map(text(of:)).joined(separator: "; ")) мм"
        case .circularArray:
            let sweep = feature.angle.flatMap { $0 == .number(360) ? nil : ", \(text(of: $0))°" } ?? ""
            return "«\(base)» × \(shown(feature.count)) вокруг \(feature.axis ?? "z")\(sweep)"
        case .shell: return "«\(base)», стенка \(shown(feature.distance)) мм, открыто: \(facings(feature.faces))"
        case .mirror: return "«\(base)» + отражение, плоскость ⟂ \(feature.axis ?? "x")"
        case .move: return "«\(base)» на \((feature.step ?? []).map(text(of:)).joined(separator: "; ")) мм"
        case .rotate: return "«\(base)» на \(shown(feature.angle))° вокруг оси \(feature.axis ?? "z")"
        case .flange:
            let bend = feature.radius.map { ", радиус изгиба \(text(of: $0)) мм" } ?? ""
            return "«\(base)», \(rising(feature.toward)) на \(feature.angle.map(text(of:)) ?? "90")°, стенка \(shown(feature.height)) мм\(bend)"
        case .hole:
            var head = ""
            if let radius = feature.headRadius {
                if let depth = feature.height {
                    head = ", цековка радиус \(text(of: radius)) на \(text(of: depth)) мм"
                } else if let angle = feature.angle {
                    head = ", зенковка радиус \(text(of: radius)), угол \(text(of: angle))°"
                }
            }
            let size = feature.thread.map { "\($0) \(Self.drilled(by: feature.fit))" } ?? "радиус \(shown(feature.radius))"
            return "«\(base)», \(size), на \(shown(feature.distance)) мм вдоль \(feature.axis ?? "z")\(head)"
        case .loft:
            return "сечений: \(feature.sections?.count ?? 0), " + (feature.ruled == true ? "прямыми линиями" : "плавно")
        case .sweep:
            return "\(sketch) по пути из \(feature.path?.count ?? 0) точек" + (feature.radius.map { ", изгиб радиус \(text(of: $0)) мм" } ?? "")
        }
    }

    private static func facings(_ named: [String]?) -> String {
        let words = ["top": "верх", "bottom": "низ", "left": "лево", "right": "право", "front": "перед", "back": "зад"]
        return (named ?? []).map { words[$0] ?? $0 }.joined(separator: ", ")
    }

    /// The way a flange's wall rises, in words.
    private static func rising(_ named: String?) -> String {
        let words = ["top": "вверх", "bottom": "вниз", "left": "влево", "right": "вправо", "front": "вперёд", "back": "назад"]
        return named.map { words[$0] ?? $0 } ?? "?"
    }

    /// ", уклон 5°" for a pad or a pocket whose walls lean.
    private static func leaning(_ feature: CADFeature) -> String {
        feature.taper.map { ", уклон \(text(of: $0))°" } ?? ""
    }

    private static func edges(of feature: CADFeature) -> String {
        edges(feature.edges) + (feature.within == nil ? "" : " в рамке")
    }

    private static func edges(_ named: String?) -> String {
        switch named ?? "all" {
        case "all": "все"
        case "vertical": "вертикальные"
        case "top": "верхние"
        case "bottom": "нижние"
        case let other where other.hasPrefix("parallel-"): "вдоль \(other.dropFirst("parallel-".count))"
        case let other: other
        }
    }

    /// A number with a decimal comma, as the inspector shows them; a formula as it was typed.
    static func text(of value: CADValue) -> String {
        switch value {
        case .number(let number): number.formatted(.number.locale(Locale(identifier: "ru_RU")).grouping(.never).precision(.fractionLength(0...6)))
        case .formula(let formula): formula
        }
    }
}

extension Array {
    fileprivate subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
