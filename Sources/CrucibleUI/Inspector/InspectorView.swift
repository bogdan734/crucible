import CrucibleCore
import SwiftUI

struct InspectorView: View {
    let model: InspectorModel
    let component: ComponentID?
    let level: Level
    let highlight: ParamKey?

    var body: some View {
        let rows = component.map { model.rows(for: $0, level: level) } ?? []
        if rows.isEmpty {
            ContentUnavailableView("Выберите деталь", systemImage: "slider.horizontal.3")
        } else {
            Form {
                ForEach(groups(of: rows), id: \.name) { group in
                    Section(group.name) {
                        ForEach(group.rows) { row in
                            ParameterRowView(row: row, model: model, isHighlighted: row.key == highlight)
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }

    private func groups(of rows: [InspectorModel.Row]) -> [(name: String, rows: [InspectorModel.Row])] {
        var order: [String] = []
        for row in rows where !order.contains(row.group) { order.append(row.group) }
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
        .help(row.doc ?? "")
        .onAppear { text = row.editText }
        .onChange(of: row.editText) { text = row.editText }
    }

    @ViewBuilder private var control: some View {
        switch row.control {
        case .text(let unit):
            HStack(spacing: 6) {
                Text(row.title).frame(maxWidth: .infinity, alignment: .leading)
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
        case .sketch:
            HStack(spacing: 6) {
                Text(row.title).frame(maxWidth: .infinity, alignment: .leading)
                Text(row.valueText).foregroundStyle(.secondary)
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
