import CrucibleCAD
import SwiftUI

/// A sheet for drawing and constraining the sketch of a step: tools above, the picture, and on the right what the picks can
/// be given and every constraint the sketch has. What is drawn goes back to the part when the person is done, as one change.
struct SketchEditor: View {
    let title: String
    /// Puts the drawn sketch in its step; the sheet stays open when the part refuses it.
    let commit: (CADSketch) async -> FeatureTreeModel.Outcome
    let close: () -> Void

    @State private var editor: SketchEditorModel
    @State private var frame = SketchFrame(centre: [20, 15], pixelsPerUnit: 8)
    @State private var canvasSize = CGSize(width: 520, height: 420)
    @State private var refusal: String?

    init(title: String, editor: SketchEditorModel, commit: @escaping (CADSketch) async -> FeatureTreeModel.Outcome, close: @escaping () -> Void) {
        self.title = title
        self.commit = commit
        self.close = close
        _editor = State(initialValue: editor)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            toolbar
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    SketchCanvas(editor: editor, frame: $frame, size: $canvasSize)
                        .frame(minWidth: 520, minHeight: 420)
                        .background(Color(red: 0.07, green: 0.08, blue: 0.1), in: .rect(cornerRadius: 8))
                        .clipShape(.rect(cornerRadius: 8))
                        .focusable()
                        .focusEffectDisabled()
                        .onKeyPress(.escape) {
                            guard editor.anchor != nil || !editor.selection.isEmpty else { return .ignored }
                            editor.escape()
                            return .handled
                        }
                    Text(editor.summary)
                        .font(.callout)
                        .foregroundStyle(editor.problem != nil || !editor.canFinish ? Color.orange : Color.secondary)
                    Text(hint).font(.caption).foregroundStyle(.secondary)
                }
                sidePanel.frame(width: 300)
            }
            footer
        }
        .padding(16)
        .task { await editor.start() }
        .onDeleteCommand { Task { await editor.deleteSelection() } }
    }

    private var hint: String {
        switch editor.tool {
        case .select: "Клик — выбрать, ⇧-клик — добавить к выбранному, ⌫ — удалить. Точка садится на близкую точку и на начало координат."
        case .line: "Клик — начало, клик — конец; линии идут цепью. Esc — закончить цепь."
        case .rectangle: "Два клика — противоположные углы. Размеры задаются после, выбрав линию."
        case .circle: "Клик — центр, клик — точка на круге."
        case .arc: "Клик — центр, клик — начало, клик — конец: дуга идёт от начала против часовой стрелки."
        }
    }

    // MARK: Parts

    private var toolbar: some View {
        HStack(spacing: 10) {
            Picker("Инструмент", selection: Binding(get: { editor.tool }, set: { editor.use($0) })) {
                Label("Выбор", systemImage: "cursorarrow").tag(SketchEditorModel.Tool.select)
                Label("Линия", systemImage: "line.diagonal").tag(SketchEditorModel.Tool.line)
                Label("Прямоугольник", systemImage: "rectangle").tag(SketchEditorModel.Tool.rectangle)
                Label("Круг", systemImage: "circle").tag(SketchEditorModel.Tool.circle)
                Label("Дуга", systemImage: "point.topleft.down.curvedto.point.bottomright.up").tag(SketchEditorModel.Tool.arc)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Divider().frame(height: 18)
            Group {
                Button("Отменить", systemImage: "arrow.uturn.backward") { Task { await editor.undo() } }
                    .disabled(!editor.canUndo)
                Button("Удалить выбранное", systemImage: "trash") { Task { await editor.deleteSelection() } }
                    .disabled(editor.selection.isEmpty)
                Button("Вспомогательная линия: вкл/выкл", systemImage: "square.dashed") { Task { await editor.toggleConstruction() } }
                    .disabled(editor.selection.isEmpty)
                Button("Снять выбор и бросить начатое", systemImage: "xmark.circle") { editor.escape() }
                    .disabled(editor.anchor == nil && editor.selection.isEmpty)
            }
            .labelStyle(.iconOnly)
            Spacer()
            Group {
                Button("Приблизить", systemImage: "plus.magnifyingglass") { frame.pixelsPerUnit *= 1.25 }
                Button("Отдалить", systemImage: "minus.magnifyingglass") { frame.pixelsPerUnit /= 1.25 }
                Button("Показать всё", systemImage: "arrow.up.left.and.down.right.magnifyingglass") {
                    frame = .showing(editor.geometry, size: canvasSize)
                }
            }
            .labelStyle(.iconOnly)
        }
        .buttonStyle(.borderless)
        .controlSize(.large)
    }

    private var sidePanel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Выбрано").font(.subheadline.bold())
            Text(editor.selection.isEmpty ? "ничего" : editor.selectionSummary).font(.callout).foregroundStyle(.secondary)
            let options = editor.options
            if !options.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), spacing: 6)], alignment: .leading, spacing: 6) {
                    ForEach(options) { option in
                        Button(option.title) { Task { await editor.add(option) } }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
            Divider()
            Text("Зависимости: \(editor.sketch.constraints.count)").font(.subheadline.bold())
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(editor.constraintRows) { row in
                        ConstraintLine(
                            row: row, setValue: { await editor.setValue($0, ofConstraint: row.index) },
                            remove: { await editor.removeConstraint(row.index) })
                    }
                }
            }
        }
    }

    private var footer: some View {
        HStack {
            if let refusal { Text(refusal).font(.caption).foregroundStyle(.red).lineLimit(2) }
            Spacer()
            Button("Отмена", role: .cancel, action: close)
            Button("Готово") { Task { await finish() } }
                .disabled(!editor.canFinish)
                .help(editor.canFinish ? "Вернуть эскиз в деталь" : "Эскиз нужно довести до замкнутого контура без противоречий")
        }
    }

    private func finish() async {
        guard let sketch = editor.finished() else { return }
        guard editor.isChanged else { return close() }
        switch await commit(sketch) {
        case .applied: close()
        case .rejected(let why): refusal = why
        }
    }
}

/// One constraint in the list: what it is and holds, its number when it has one, and a button to take it away.
private struct ConstraintLine: View {
    let row: SketchEditorModel.ConstraintRow
    /// True when the typed text was taken; when it was not, the field goes back to the number the sketch has.
    let setValue: (String) async -> Bool
    let remove: () async -> Void

    @State private var text = ""

    var body: some View {
        HStack(spacing: 6) {
            if let trouble = row.trouble {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    .help(trouble == .conflicting ? "Противоречит другим зависимостям" : "Повторяет другую зависимость")
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.caption.bold())
                Text(row.subject).font(.caption2).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 4)
            if row.number != nil {
                TextField("", text: $text)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 72)
                    .onSubmit { Task { if await !setValue(text) { text = row.number ?? "" } } }
                Text("мм").font(.caption).foregroundStyle(.secondary)
            }
            Button("Убрать зависимость", systemImage: "trash") { Task { await remove() } }
                .labelStyle(.iconOnly)
                .buttonStyle(.borderless)
        }
        .onAppear { text = row.number ?? "" }
        .onChange(of: row.number) { text = row.number ?? "" }
    }
}
