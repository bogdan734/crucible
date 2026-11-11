import CrucibleCore
import CrucibleGeometry
import SwiftUI

/// A CAD part checked for 3D printing: the limits to check against, the way up while it prints, and what the check found, with
/// all six ways up side by side.
struct PrintView: View {
    let model: PrintModel
    let part: ComponentID

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            limit(
                "Стенка не тоньше", unit: "мм", value: Binding(get: { model.minWall(of: part) }, set: { model.setMinWall($0, of: part) }),
                help: "Тоньше принтер кладёт плохо. 1,2 мм — три прохода сопла 0,4 мм; уточните по своему принтеру")
            limit(
                "Угол нависания", unit: "°", value: Binding(get: { model.angle(of: part) }, set: { model.setAngle($0, of: part) }),
                help: "Грань, что наклонена от вертикали сильнее, висит над пустотой и просит опоры. 45° — обычное правило")
            Picker("Вверх при печати", selection: Binding(get: { model.up(of: part) }, set: { model.setUp($0, of: part) })) {
                ForEach(PrintUp.all, id: \.self) { Text($0.name).tag($0) }
            }
            .help("Как деталь стоит на столе, по осям самой детали; проверка меряет все шесть, здесь выбран тот, о котором речь выше")
            HStack {
                Button("Проверить", systemImage: "printer") { Task { await model.run(part) } }
                    .disabled(!model.canRun || model.busy != nil)
                    .help(model.canRun ? "Тонкие стенки и нависания; модель не меняется" : CADMessage.noEngine)
                if model.busy == part { ProgressView().controlSize(.small) }
            }
            outcome
        }
        .padding(.vertical, 2)
    }

    /// A number with its unit after it, laid out as the numbers of the part are.
    private func limit(_ title: String, unit: String, value: Binding<Double>, help: String) -> some View {
        HStack(spacing: 6) {
            Text(title).frame(maxWidth: .infinity, alignment: .leading)
            TextField("", value: value, format: .number)
                .labelsHidden().textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing).frame(width: 88)
            Text(unit).foregroundStyle(.secondary).frame(width: 40, alignment: .leading)
        }
        .help(help)
    }

    @ViewBuilder private var outcome: some View {
        switch model.outcome(of: part) {
        case .checked(let report)?:
            let up = model.up(of: part)
            ForEach(Array(PrintModel.lines(of: report, up: up).enumerated()), id: \.offset) { index, line in
                Text(line).font(.caption).foregroundStyle(isProblem(line: index, in: report, up: up) ? Color.red : Color.secondary)
            }
            ways(of: report, chosen: up)
        case .refused(let message)?:
            Text(message).font(.caption).foregroundStyle(.red)
        case nil:
            EmptyView()
        }
    }

    /// The first line of a check is about the walls and the second about the way up chosen; the rest are advice.
    private func isProblem(line index: Int, in report: PrintCheck.Report, up: PrintUp) -> Bool {
        switch index {
        case 0: report.walls.thinArea > 0
        case 1: (report.orientations.first { $0.up == up }?.area ?? 0) > 0
        default: false
        }
    }

    private func ways(of report: PrintCheck.Report, chosen: PrintUp) -> some View {
        Grid(alignment: .trailing, horizontalSpacing: 14, verticalSpacing: 2) {
            GridRow {
                Text("Вверх").gridColumnAlignment(.leading)
                Text("Нависает, мм²")
                Text("Высота, мм")
            }
            .foregroundStyle(.secondary)
            ForEach(report.orientations, id: \.up) { way in
                GridRow {
                    Text(way.up.name)
                    Text(PrintModel.squareMillimetres(way.area))
                    Text(PrintModel.millimetres(way.height))
                }
                .bold(way.up == chosen)
            }
        }
        .font(.caption.monospacedDigit())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Шесть способов поставить деталь, лучший первым")
    }
}
