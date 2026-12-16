import CrucibleCore
import SwiftUI

struct InspectorView: View {
    let model: InspectorModel
    let component: ComponentID?
    let level: Level
    let highlight: ParamKey?
    /// Lists the steps of a CAD part and edits them; without it a CAD part shows only its numbers.
    var features: FeatureTreeModel?
    /// Asks whether a CAD part holds a load; without it a CAD part has no such section.
    var strength: StrengthModel?
    /// Asks where the temperature of a CAD part settles, and whether it holds there; without it a CAD part has no such section.
    var heat: HeatModel?
    /// Puts a CAD part, or an assembly, on paper; without it they have no such section.
    var drawing: DrawingModel?
    /// Lays a sheet-metal CAD part flat; without it such a part has no such section.
    var flat: FlatModel?
    /// Checks a CAD part for 3D printing; without it a CAD part has no such section.
    var printing: PrintModel?

    var body: some View {
        let rows = component.map { model.rows(for: $0, level: level) } ?? []
        if rows.isEmpty {
            ContentUnavailableView("Выберите деталь", systemImage: "slider.horizontal.3")
        } else {
            let steps = component.flatMap { id in features.map { !$0.rows(of: id).isEmpty } } ?? false
            Form {
                if steps, let component, let features {
                    Section("Операции") { FeatureTreeView(model: features, part: component) }
                }
                if steps, let component, let strength {
                    Section("Прочность") { StrengthView(model: strength, part: component) }
                }
                if steps, let component, let heat {
                    Section("Нагрев") { HeatView(model: heat, part: component) }
                }
                if let component, let drawing, steps || drawing.isAssembly(component) {
                    Section("Чертёж") { DrawingView(model: drawing, part: component) }
                }
                if steps, let component, let flat, flat.isSheetMetal(component) {
                    Section("Развёртка") { FlatView(model: flat, part: component) }
                }
                if steps, let component, let printing {
                    Section("Печать") { PrintView(model: printing, part: component) }
                }
                if let component, let card = CardSummary.lines(of: component, in: model.store.graph, registry: model.store.registry) {
                    Section(card.title) {
                        ForEach(Array(card.lines.enumerated()), id: \.offset) { _, line in
                            Text(line).textSelection(.enabled)
                        }
                    }
                }
                ForEach(groups(of: rows, numbersFirst: steps), id: \.name) { group in
                    Section(group.name) {
                        ForEach(group.rows) { row in
                            ParameterRowView(row: row, model: model, isHighlighted: row.key == highlight)
                        }
                    }
                }
                if let component {
                    Section {
                        AddParameterRow(model: model, component: component)
                    } footer: {
                        Text("Свой параметр можно звать по имени в формулах: «= хорда * 0,12».")
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    /// The sections in the order the spec lists them; a part with steps puts its own numbers, which the steps are written in,
    /// right under them.
    private func groups(of rows: [InspectorModel.Row], numbersFirst: Bool) -> [(name: String, rows: [InspectorModel.Row])] {
        var order: [String] = []
        for row in rows where !order.contains(row.group) { order.append(row.group) }
        if numbersFirst, let at = order.firstIndex(of: InspectorModel.customGroup) { order.insert(order.remove(at: at), at: 0) }
        return order.map { name in (name, rows.filter { $0.group == name }) }
    }
}

private struct ParameterRowView: View {
    let row: InspectorModel.Row
    let model: InspectorModel
    let isHighlighted: Bool

    @State private var text = ""
    @State private var message: String?
    @State private var messageIsError = false
    @State private var editingSketch = false

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            control
            if let hint = row.hint {
                Text(hint).font(.caption).foregroundStyle(.secondary)
            }
            if let message {
                Text(message).font(.caption).foregroundStyle(messageIsError ? Color.red : Color.orange)
            }
        }
        .padding(.vertical, 2)
        .background(isHighlighted ? Color.accentColor.opacity(0.18) : .clear, in: .rect(cornerRadius: 6))
        .help(row.formula.map { "Формула: \($0)" } ?? row.doc ?? "")
        .contextMenu {
            if row.isCustom {
                Button("Удалить параметр", role: .destructive) { report(model.removeParameter(row)) }
            }
        }
        .onAppear { text = row.editText }
        .onChange(of: row.editText) { text = row.editText }
    }

    @ViewBuilder private var control: some View {
        switch row.control {
        case .text(let unit):
            HStack(spacing: 6) {
                Text(row.title).frame(maxWidth: .infinity, alignment: .leading)
                if row.formula != nil {
                    Image(systemName: "function").foregroundStyle(.secondary).help("Значение считается по формуле")
                }
                TextField("", text: $text)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 88)
                    .onSubmit { report(model.commit(text, row: row)) }
                Text(unit).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
            }
        case .choice(let options, let selected):
            Picker(row.title, selection: Binding(get: { selected }, set: { report(model.set(.choice($0), row: row)) })) {
                ForEach(options) { Text($0.title).tag($0.id) }
            }
        case .flag(let on):
            Toggle(row.title, isOn: Binding(get: { on }, set: { report(model.set(.flag($0), row: row)) }))
        case .label:
            HStack(spacing: 6) {
                Text(row.title).frame(maxWidth: .infinity, alignment: .leading)
                Text(row.valueText).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            }
        case .sketch:
            HStack(spacing: 6) {
                Text(row.title).frame(maxWidth: .infinity, alignment: .leading)
                Text(row.valueText).foregroundStyle(.secondary)
                Button("Изменить…") { editingSketch = true }
            }
            .sheet(isPresented: $editingSketch) {
                if let sketch = model.sketch(of: row) {
                    ProfileEditor(
                        title: row.title, outline: sketch.outline, smooth: sketch.smooth,
                        onDone: { editor in
                            report(model.commitSketch(editor, row: row))
                            editingSketch = false
                        },
                        onCancel: { editingSketch = false })
                }
            }
        }
    }

    private func report(_ result: InspectorModel.CommitResult) {
        switch result {
        case .applied(let warnings):
            message = warnings.first
            messageIsError = false
        case .rejected(let reason):
            message = reason
            messageIsError = true
            text = row.editText
        }
    }
}

/// Adds a parameter of the owner's to the selected component.
private struct AddParameterRow: View {
    let model: InspectorModel
    let component: ComponentID

    @State private var name = ""
    @State private var value = ""
    @State private var unit: UnitSymbol = "m"
    @State private var message: String?

    private static let units: [(UnitSymbol, String)] = [
        ("m", "м"), ("mm", "мм"), ("deg", "°"), ("1", "без единиц"), ("%", "%"), ("kg", "кг"), ("N", "Н"),
        ("m/s", "м/с"), ("kPa", "кПа"), ("s", "с"), ("degC", "°C"),
    ]

    var body: some View {
        // Two lines, and the fields say what they are in a hint: a form turns a field's title into a label beside it, and in the
        // width of the inspector the label leaves the field no room and wraps letter by letter.
        VStack(alignment: .leading, spacing: 6) {
            TextField("Имя", text: $name, prompt: Text("Имя")).labelsHidden().textFieldStyle(.roundedBorder)
            HStack(spacing: 6) {
                TextField("Значение", text: $value, prompt: Text("Значение")).labelsHidden().textFieldStyle(.roundedBorder)
                Picker("", selection: $unit) {
                    ForEach(Self.units, id: \.0) { Text($0.1).tag($0.0) }
                }
                .labelsHidden()
                .frame(width: 96)
                Button("Добавить", systemImage: "plus") { add() }
                    .labelStyle(.iconOnly)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || value.isEmpty)
            }
            if let message { Text(message).font(.caption).foregroundStyle(.red) }
        }
    }

    private func add() {
        switch model.addParameter(name: name, unit: unit, value: value, to: component) {
        case .applied:
            name = ""
            value = ""
            message = nil
        case .rejected(let reason):
            message = reason
        }
    }
}
