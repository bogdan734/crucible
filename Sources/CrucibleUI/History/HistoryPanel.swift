import Charts
import CrucibleCore
import SwiftUI

/// The runs kept with the project. Pick A and B to compare their numbers, their Cd over time and what changed.
struct HistoryPanel: View {
    let store: ProjectStore
    let onClose: () -> Void

    @State private var first: RunRecord.ID?
    @State private var second: RunRecord.ID?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("История прогонов").font(.title3.bold())
            if store.runs.isEmpty {
                ContentUnavailableView("Прогонов пока нет", systemImage: "clock", description: Text("Нажмите «Продуть»: каждый прогон сохраняется здесь."))
            } else {
                List {
                    ForEach(store.runs.reversed()) { run in row(run) }
                }
                .frame(minHeight: 160, maxHeight: 220)
                if let a = run(first), let b = run(second) {
                    CompareView(a: a, b: b, model: CompareModel(a: a, b: b, registry: store.registry))
                } else {
                    Text("Отметьте прогон A и прогон B.").foregroundStyle(.secondary)
                }
            }
            HStack {
                Spacer()
                Button("Закрыть", action: onClose).keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 720)
        .onAppear {
            second = store.runs.last?.id
            first = store.runs.dropLast().last?.id
        }
    }

    private func run(_ id: RunRecord.ID?) -> RunRecord? { id.flatMap { id in store.runs.first { $0.id == id } } }

    private func row(_ run: RunRecord) -> some View {
        HStack {
            TextField("Подпись", text: Binding(get: { run.label }, set: { store.rename(run: run.id, to: $0) }))
                .textFieldStyle(.plain)
            Text(run.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary)
            if let cd = run.result.metrics["cd"] { Text("Cd \(FlowHUD.number(cd.value))").monospacedDigit() }
            Toggle("A", isOn: Binding(get: { first == run.id }, set: { if $0 { first = run.id } })).toggleStyle(.button)
            Toggle("B", isOn: Binding(get: { second == run.id }, set: { if $0 { second = run.id } })).toggleStyle(.button)
        }
        .contextMenu {
            Button("Удалить прогон", role: .destructive) { store.forget(run.id) }
        }
    }
}

private struct CompareView: View {
    let a: RunRecord
    let b: RunRecord
    let model: CompareModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 4) {
                GridRow {
                    Text("")
                    Text("A: \(a.label)").bold()
                    Text("B: \(b.label)").bold()
                    Text("Изменение").bold()
                }
                ForEach(model.metrics) { metric in
                    GridRow {
                        Text(metric.title)
                        Text(metric.a).monospacedDigit()
                        Text(metric.b).monospacedDigit()
                        Text(metric.change).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
            }
            Chart {
                ForEach(series(a), id: \.x) { point in
                    LineMark(x: .value("время, с", point.x), y: .value("Cd", point.y), series: .value("Прогон", "A"))
                        .foregroundStyle(by: .value("Прогон", "A"))
                }
                ForEach(series(b), id: \.x) { point in
                    LineMark(x: .value("время, с", point.x), y: .value("Cd", point.y), series: .value("Прогон", "B"))
                        .foregroundStyle(by: .value("Прогон", "B"))
                }
            }
            .chartForegroundStyleScale(["A": Color(red: 0.36, green: 0.58, blue: 0.95), "B": Color(red: 0.95, green: 0.62, blue: 0.22)])
            .chartXAxisLabel("время, с")
            .chartYAxisLabel("Cd")
            .frame(height: 160)
            if model.changes.isEmpty {
                Text("Модели одинаковые: разница только в режиме или настройках прогона.").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Что поменялось").font(.headline)
                ForEach(model.changes) { change in
                    Text("\(change.component) · \(change.parameter): \(change.a) → \(change.b)").font(.callout)
                }
            }
        }
    }

    private func series(_ run: RunRecord) -> [SIMD2<Double>] { run.result.series["cd"] ?? [] }
}
