import CrucibleCAD
import CrucibleCore
import SwiftUI

/// The steps of a CAD part in the order they run: what each does, and the numbers to change it by.
struct FeatureTreeView: View {
    let model: FeatureTreeModel
    let part: ComponentID

    @State private var open: Set<String>
    @State private var message: String?
    /// The step whose sketch is open in the editor.
    @State private var sketching: SketchTarget?
    /// Where the mass is and how much there is, read from the built part.
    @State private var mass: [String] = []

    private struct SketchTarget: Identifiable {
        let id: String
    }

    /// `expanded` names the steps shown open, for a picture of the numbers; by default all are closed.
    init(model: FeatureTreeModel, part: ComponentID, expanded: Set<String> = []) {
        self.model = model
        self.part = part
        _open = State(initialValue: expanded)
    }

    var body: some View {
        let rows = model.rows(of: part)
        VStack(alignment: .leading, spacing: 2) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                DisclosureGroup(isExpanded: expansion(of: row.id)) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let words = row.words {
                            TypedField(label: "слова", text: words) { typed in report(await model.edit(words: typed, of: row.id, in: part)) }
                        }
                        if let thread = row.thread {
                            TypedField(label: "резьба", text: thread) { typed in report(await model.edit(thread: typed, of: row.id, in: part)) }
                        }
                        if let designation = row.designation {
                            TypedField(label: "номер", text: designation) { typed in report(await model.edit(designation: typed, of: row.id, in: part)) }
                        }
                        if let head = row.head {
                            TypedField(label: "головка", text: head) { typed in report(await model.edit(head: typed, of: row.id, in: part)) }
                        }
                        ForEach(row.numbers) { number in
                            NumberField(number: number) { typed in await commit(typed, number: number, of: row) }
                        }
                        if row.hasSketch, model.canDraw {
                            Button("Эскиз…", systemImage: "pencil.and.ruler") { sketching = SketchTarget(id: row.id) }
                                .controlSize(.small)
                                .help("Рисовать и задавать зависимости эскиза этого шага")
                        }
                        HStack(spacing: 6) {
                            Button("Выше", systemImage: "chevron.up") { run { await model.move(row.id, to: index - 1, in: part) } }
                                .disabled(index == 0)
                            Button("Ниже", systemImage: "chevron.down") { run { await model.move(row.id, to: index + 1, in: part) } }
                                .disabled(index == rows.count - 1)
                            Spacer()
                            Button("Удалить", systemImage: "trash", role: .destructive) { run { await model.remove(row.id, in: part) } }
                                .disabled(!row.canRemove)
                                .help(row.canRemove ? "Убрать шаг" : "Этот шаг нужен другому шагу или это результат")
                        }
                        .controlSize(.small)
                    }
                    .padding(.top, 4)
                    .padding(.leading, 26)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: row.kind.symbol).frame(width: 18).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(row.title)
                            Text(row.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        if row.isResult {
                            Text("результат").font(.caption2).padding(.horizontal, 6).padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.18), in: .capsule)
                        }
                    }
                    .help(row.id)
                }
                .padding(.vertical, 2)
            }
            Menu("Добавить шаг", systemImage: "plus") {
                item(.box)
                item(.cylinder)
                item(.sphere)
                item(.gear)
                item(.text)
                Divider()
                item(.extrude)
                item(.cut)
                item(.hole)
                item(.holeRow)
                item(.holeCircle)
                Divider()
                item(.fillet)
                item(.chamfer)
                item(.shell)
                item(.mirror)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .padding(.top, 4)
            if let message { Text(message).font(.caption).foregroundStyle(.red) }
            if let problem = model.problem { Text(problem).font(.caption).foregroundStyle(.red) }
            ForEach(mass, id: \.self) { Text($0).font(.caption).foregroundStyle(.secondary) }
        }
        .task(id: model.massKey(of: part)) { mass = await model.massLines(of: part) }
        .disabled(model.busy)
        .sheet(item: $sketching) { target in
            if let source = model.sketchSource(of: target.id, in: part) {
                SketchEditor(
                    title: "Эскиз шага «\(target.id)»", editor: SketchEditorModel(sketch: source.sketch, solver: source.solver),
                    commit: { draft in await model.edit(sketch: draft, of: target.id, in: part) }, close: { sketching = nil })
            }
        }
    }

    private func expansion(of id: String) -> Binding<Bool> {
        Binding(get: { open.contains(id) }, set: { if $0 { open.insert(id) } else { open.remove(id) } })
    }

    private func item(_ addition: FeatureAddition) -> some View {
        Button(addition.title, systemImage: addition.symbol) { add(addition) }
    }

    /// Opens the first step the addition brought, to show the numbers it started with.
    private func add(_ addition: FeatureAddition) {
        Task {
            let known = Set(model.rows(of: part).map(\.id))
            guard report(await model.add(addition, to: part)) else { return }
            if let added = model.rows(of: part).first(where: { !known.contains($0.id) }) { open.insert(added.id) }
        }
    }

    private func commit(_ typed: String, number: FeatureTreeModel.Number, of row: FeatureTreeModel.Row) async -> Bool {
        report(await model.edit(number.field, of: row.id, to: typed, in: part))
    }

    private func run(_ action: @escaping () async -> FeatureTreeModel.Outcome) {
        Task { _ = report(await action()) }
    }

    /// Keeps what an edit says when it is refused; true when it was made.
    @discardableResult
    private func report(_ outcome: FeatureTreeModel.Outcome) -> Bool {
        switch outcome {
        case .applied:
            message = nil
            return true
        case .rejected(let why):
            message = why
            return false
        }
    }
}

/// What a step keeps as it is typed, the words of a text or the thread of a bolt: no unit and no formula, and it is built before
/// it is kept.
private struct TypedField: View {
    let label: String
    let text: String
    /// True when the typed text was taken; when it was not, the field goes back to the text the step has.
    let onCommit: (String) async -> Bool

    @State private var typed = ""

    var body: some View {
        HStack(spacing: 6) {
            Text(label).frame(maxWidth: .infinity, alignment: .leading)
            // As wide as a number's field and its unit together, so that the right edges stand in line; the border of a field is
            // drawn on its edge, and the two points keep the right side of it from being cut.
            TextField("", text: $typed)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .frame(width: 120)
                .padding(.trailing, 2)
                .onSubmit { Task { if await !onCommit(typed) { typed = text } } }
        }
        .onAppear { typed = text }
        .onChange(of: text) { typed = text }
    }
}

private struct NumberField: View {
    let number: FeatureTreeModel.Number
    /// True when the typed text was taken; when it was not, the field goes back to the number the part has.
    let onCommit: (String) async -> Bool

    @State private var text = ""

    var body: some View {
        HStack(spacing: 6) {
            Text(number.label).frame(maxWidth: .infinity, alignment: .leading)
            if case .formula? = FeatureTreeModel.value(from: number.text) {
                Image(systemName: "function").foregroundStyle(.secondary).help("Значение считается по формуле")
            }
            TextField("", text: $text)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.trailing)
                .frame(width: 88)
                .onSubmit { Task { if await !onCommit(text) { text = number.text } } }
            Text(number.field.unit).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
        }
        .onAppear { text = number.text }
        .onChange(of: number.text) { text = number.text }
    }
}

extension FeatureAddition {
    fileprivate var symbol: String {
        switch self {
        case .box: "cube"
        case .cylinder: "cylinder"
        case .sphere: "circle.fill"
        case .gear: "gearshape"
        case .text: "textformat"
        case .extrude: "arrow.up.to.line"
        case .cut: "arrow.down.to.line"
        case .hole: "circle.dashed"
        case .holeRow: "ellipsis"
        case .holeCircle: "circle.dotted"
        case .fillet: "rectangle.roundedtop"
        case .chamfer: "square.split.diagonal"
        case .shell: "cube.transparent"
        case .mirror: "flip.horizontal"
        }
    }
}

extension CADFeature.Kind {
    fileprivate var symbol: String {
        switch self {
        case .box: "cube"
        case .cylinder: "cylinder"
        case .sphere: "circle.fill"
        case .spring: "scribble.variable"
        case .gear: "gearshape"
        case .text: "textformat"
        case .bolt: "wrench.and.screwdriver"
        case .nut: "hexagon"
        case .washer: "circle.circle"
        case .key: "capsule"
        case .bearing: "circle.dashed"
        case .cut: "minus.square"
        case .union: "plus.square"
        case .common: "square.on.square.intersection.dashed"
        case .pad: "arrow.up.to.line"
        case .pocket: "arrow.down.to.line"
        case .revolve: "arrow.triangle.2.circlepath"
        case .fillet: "rectangle.roundedtop"
        case .chamfer: "square.split.diagonal"
        case .import: "square.and.arrow.down"
        case .linearArray: "rectangle.split.3x1"
        case .circularArray: "circle.dotted"
        case .shell: "cube.transparent"
        case .mirror: "flip.horizontal"
        case .hole: "circle.dashed"
        case .loft: "square.stack.3d.up"
        case .sweep: "point.topleft.down.curvedto.point.bottomright.up"
        case .move: "arrow.up.and.down.and.arrow.left.and.right"
        case .rotate: "rotate.right"
        case .flange: "arrow.turn.up.right"
        }
    }
}

extension FeatureTreeModel.Field {
    fileprivate var unit: String {
        switch self {
        case .angle, .taper: "°"
        case .count: "шт."
        case .turns: "вит."
        default: "мм"
        }
    }
}
