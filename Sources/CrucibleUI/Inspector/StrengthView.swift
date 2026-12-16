import CrucibleCAD
import CrucibleCore
import SwiftUI

/// The strength study of a CAD part: a material, what holds it and what pushes it, and the answer in words.
struct StrengthView: View {
    let model: StrengthModel
    let part: ComponentID
    @State private var plot: StressPlotModel?

    var body: some View {
        let draft = model.draft(of: part)
        VStack(alignment: .leading, spacing: 8) {
            Picker("Материал", selection: material) {
                ForEach(CADMaterials.all, id: \.name) { Text(StrengthModel.title(of: $0.name)).tag($0.name) }
            }
            Text("Опоры: эти места не двигаются").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(draft.supports.enumerated()), id: \.offset) { index, support in
                HStack {
                    placePicker(Binding(get: { support.place }, set: { place in model.update(part) { $0.changeSupport(index) { $0.place = place } } }))
                    Button("Убрать опору", systemImage: "minus.circle") { model.update(part) { $0.removeSupport(index) } }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            Menu("Добавить опору", systemImage: "plus") {
                ForEach(StrengthModel.Place.allCases) { place in
                    Button(place.title) { model.update(part) { $0.supports.append(.init(place: place)) } }
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            Text("Нагрузки").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(draft.loads.enumerated()), id: \.offset) { index, load in loadRow(load, at: index) }
            Menu("Добавить нагрузку", systemImage: "plus") {
                ForEach(StrengthModel.Place.allCases) { place in
                    Button(place.title) { model.update(part) { $0.loads.append(.init(place: place, force: [0, 0, -100])) } }
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
            HStack {
                Button("Рассчитать", systemImage: "play.fill") { Task { await model.run(part) } }
                    .disabled(!model.canRun || model.busy != nil)
                    .help(model.canRun ? "Сетка из тетраэдров и решение CalculiX на точном теле детали" : CADMessage.noEngine)
                if model.busy == part { ProgressView().controlSize(.small) }
            }
            outcome
        }
        .padding(.vertical, 2)
        .sheet(item: $plot) { shown in
            VStack(spacing: 0) {
                StressPlotView(model: shown)
                Button("Закрыть") { plot = nil }.keyboardShortcut(.cancelAction).padding(.bottom, 12)
            }
        }
    }

    private var material: Binding<String> {
        Binding(get: { model.draft(of: part).material }, set: { name in model.update(part) { $0.material = name } })
    }

    private func placePicker(_ place: Binding<StrengthModel.Place>) -> some View {
        Picker("Место", selection: place) {
            ForEach(StrengthModel.Place.allCases) { Text($0.title).tag($0) }
        }
        .labelsHidden()
    }

    private func loadRow(_ load: StrengthModel.Load, at index: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                placePicker(Binding(get: { load.place }, set: { place in model.update(part) { $0.changeLoad(index) { $0.place = place } } }))
                Button("Убрать нагрузку", systemImage: "minus.circle") { model.update(part) { $0.removeLoad(index) } }
                    .labelStyle(.iconOnly).buttonStyle(.borderless)
            }
            Picker("Вид", selection: Binding(get: { load.isPressure }, set: { pressure in model.update(part) { $0.changeLoad(index) { $0.isPressure = pressure } } })) {
                Text("Сила, Н").tag(false)
                Text("Давление, МПа").tag(true)
            }
            .pickerStyle(.segmented).labelsHidden()
            if load.isPressure {
                number("Давление", Binding(get: { load.pressure }, set: { value in model.update(part) { $0.changeLoad(index) { $0.pressure = value } } }))
            } else {
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { axis in
                        number(["Fx", "Fy", "Fz"][axis], Binding(get: { load.force[axis] }, set: { value in model.update(part) { $0.changeLoad(index) { $0.force[axis] = value } } }))
                    }
                }
            }
        }
        .padding(.leading, 6)
    }

    private func number(_ title: String, _ value: Binding<Double>) -> some View {
        TextField(title, value: value, format: .number)
            .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(minWidth: 56)
    }

    @ViewBuilder private var outcome: some View {
        switch model.outcome(of: part) {
        case .answered(let stress, let material)?:
            let verdict = stress.verdict
            Label(StrengthSummary.headline(stress), systemImage: Self.symbol(of: verdict))
                .foregroundStyle(Self.color(of: verdict)).font(.callout.weight(.semibold))
            ForEach(StrengthSummary.details(stress, material: material), id: \.self) { line in
                Text(line).font(.caption).foregroundStyle(.secondary)
            }
            if let field = stress.fieldFile {
                Button("Показать напряжения", systemImage: "cube.transparent") {
                    let shown = StressPlotModel(limit: Float(material.yieldStrength / 1e6))
                    plot = shown
                    Task { await model.loadPlot(shown, of: part, field: field, meshSize: stress.meshSize) }
                }
                .help("Деталь, раскрашенная напряжением по Мизесу: синее — без нагрузки, красное — на пределе текучести")
            }
        case .refused(let message)?:
            Text(message).font(.caption).foregroundStyle(.red)
        case nil:
            EmptyView()
        }
    }

    private static func symbol(of verdict: CADStress.Verdict) -> String {
        switch verdict {
        case .holds: "checkmark.circle.fill"
        case .yieldsOnlyAtASupport: "exclamationmark.triangle.fill"
        case .yields: "xmark.octagon.fill"
        }
    }

    private static func color(of verdict: CADStress.Verdict) -> Color {
        switch verdict {
        case .holds: .green
        case .yieldsOnlyAtASupport: .orange
        case .yields: .red
        }
    }
}
