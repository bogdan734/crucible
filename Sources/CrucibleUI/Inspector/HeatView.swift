import CrucibleCAD
import CrucibleCore
import SwiftUI

/// The heat study of a CAD part: a material, the faces held at a temperature, the heat let in, the air, and the answer in words.
struct HeatView: View {
    let model: HeatModel
    let part: ComponentID

    var body: some View {
        let draft = model.draft(of: part)
        VStack(alignment: .leading, spacing: 8) {
            Picker("Материал", selection: material) {
                ForEach(CADMaterials.all, id: \.name) { Text(StrengthModel.title(of: $0.name)).tag($0.name) }
            }
            Text("Грани с заданной температурой").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(draft.held.enumerated()), id: \.offset) { index, held in
                HStack {
                    placePicker(Binding(get: { held.place }, set: { place in model.update(part) { $0.changeHeld(index) { $0.place = place } } }))
                    number("°C", Binding(get: { held.celsius }, set: { value in model.update(part) { $0.changeHeld(index) { $0.celsius = value } } }))
                    unit("°C")
                    Button("Убрать грань", systemImage: "minus.circle") { model.update(part) { $0.removeHeld(index) } }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            placeMenu("Добавить грань с температурой") { place in model.update(part) { $0.held.append(.init(place: place, celsius: 100)) } }
            Text("Приток тепла через грань, Вт").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(draft.inflows.enumerated()), id: \.offset) { index, inflow in
                HStack {
                    placePicker(Binding(get: { inflow.place }, set: { place in model.update(part) { $0.changeInflow(index) { $0.place = place } } }))
                    number("Вт", Binding(get: { inflow.watts }, set: { value in model.update(part) { $0.changeInflow(index) { $0.watts = value } } }))
                    unit("Вт")
                    Button("Убрать приток", systemImage: "minus.circle") { model.update(part) { $0.removeInflow(index) } }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            placeMenu("Добавить приток тепла") { place in model.update(part) { $0.inflows.append(.init(place: place, watts: 100)) } }
            Toggle("Воздух вокруг детали", isOn: binding(\.airOn))
            if draft.airOn {
                HStack(spacing: 4) {
                    number("Вт/(м² К)", binding(\.coefficient))
                    unit("Вт/(м²·К)")
                    number("°C", binding(\.ambient))
                    unit("°C")
                }
                .padding(.leading, 6)
            }
            HStack {
                Text("Тепло внутри, Вт")
                number("Вт", binding(\.power))
            }
            Text("Опоры: держат деталь, и рост от нагрева даёт напряжение").font(.caption).foregroundStyle(.secondary)
            ForEach(Array(draft.supports.enumerated()), id: \.offset) { index, place in
                HStack {
                    placePicker(Binding(get: { place }, set: { place in model.update(part) { $0.changeSupport(index, to: place) } }))
                    Button("Убрать опору", systemImage: "minus.circle") { model.update(part) { $0.removeSupport(index) } }
                        .labelStyle(.iconOnly).buttonStyle(.borderless)
                }
            }
            placeMenu("Добавить опору") { place in model.update(part) { $0.supports.append(place) } }
            HStack {
                Button("Рассчитать", systemImage: "flame") { Task { await model.run(part) } }
                    .disabled(!model.canRun || model.busy != nil)
                    .help(model.canRun ? "Теплопроводность на сетке из тетраэдров, решение CalculiX на точном теле детали" : CADMessage.noEngine)
                if model.busy == part { ProgressView().controlSize(.small) }
            }
            outcome
        }
        .padding(.vertical, 2)
    }

    private var material: Binding<String> { binding(\.material) }

    private func binding<Value>(_ path: WritableKeyPath<HeatModel.Draft, Value>) -> Binding<Value> {
        Binding(get: { model.draft(of: part)[keyPath: path] }, set: { value in model.update(part) { $0[keyPath: path] = value } })
    }

    private func placePicker(_ place: Binding<HeatModel.Place>) -> some View {
        Picker("Место", selection: place) {
            ForEach(HeatModel.Place.allCases) { Text($0.title).tag($0) }
        }
        .labelsHidden()
    }

    private func placeMenu(_ title: String, add: @escaping (HeatModel.Place) -> Void) -> some View {
        Menu(title, systemImage: "plus") {
            ForEach(HeatModel.Place.allCases) { place in Button(place.title) { add(place) } }
        }
        .menuStyle(.borderlessButton).fixedSize()
    }

    private func unit(_ text: String) -> some View { Text(text).font(.caption).foregroundStyle(.secondary) }

    private func number(_ title: String, _ value: Binding<Double>) -> some View {
        TextField(title, value: value, format: .number)
            .textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(minWidth: 56)
    }

    @ViewBuilder private var outcome: some View {
        switch model.outcome(of: part) {
        case .answered(let heat, let material)?:
            Label(HeatSummary.headline(heat), systemImage: "thermometer.medium").font(.callout.weight(.semibold))
            if let verdict = HeatSummary.verdict(heat) {
                Label(verdict.text, systemImage: Self.symbol(of: verdict.level))
                    .foregroundStyle(Self.color(of: verdict.level)).font(.callout)
            }
            ForEach(HeatSummary.details(heat, material: material), id: \.self) { line in
                Text(line).font(.caption).foregroundStyle(.secondary)
            }
        case .refused(let message)?:
            Text(message).font(.caption).foregroundStyle(.red)
        case nil:
            EmptyView()
        }
    }

    private static func symbol(of level: HeatSummary.Level) -> String {
        switch level {
        case .holds: "checkmark.circle.fill"
        case .caution: "exclamationmark.triangle.fill"
        case .yields: "xmark.octagon.fill"
        }
    }

    private static func color(of level: HeatSummary.Level) -> Color {
        switch level {
        case .holds: .green
        case .caution: .orange
        case .yields: .red
        }
    }
}
