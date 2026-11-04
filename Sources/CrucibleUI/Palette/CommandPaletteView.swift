import CrucibleCore
import SwiftUI

/// ⌘K: type a parameter's name in any language and jump to it.
struct CommandPaletteView: View {
    let model: PaletteModel
    let selection: ComponentID?
    let onPick: (PaletteModel.Result) -> Void

    @State private var query = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        let results = model.results(for: query, selection: selection)
        VStack(spacing: 0) {
            TextField("Найти параметр: скорость, степень сжатия, bore…", text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .padding(14)
                .focused($isFocused)
                .onSubmit { if let first = results.first { onPick(first) } }
            Divider()
            if results.isEmpty {
                Text(query.isEmpty ? "Начните печатать" : "Ничего не найдено")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            } else {
                List(results) { result in
                    Button { onPick(result) } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(result.title)
                                Text(result.subtitle).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(result.valueText).monospacedDigit().foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
                .listStyle(.plain)
            }
        }
        .frame(width: 520, height: 360)
        .onAppear { isFocused = true }
    }
}
