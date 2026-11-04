import CrucibleCore
import CrucibleFlow
import SwiftUI

/// The live flow, or the progress and results of the last wind-tunnel run, over the 3D view.
struct FlowHUD: View {
    let flow: FlowRunModel
    let live: LiveFlowModel

    var body: some View {
        Group {
            if live.isOn {
                LiveCard(status: live.status).hudCard()
            } else if let failure = live.failure {
                Text("Живой поток остановлен: \(failure)").foregroundStyle(.red).hudCard()
            } else {
                runCard
            }
        }
        .padding(12)
    }

    @ViewBuilder private var runCard: some View {
        switch flow.state {
        case .idle:
            EmptyView()
        case .running(let progress):
            VStack(alignment: .leading, spacing: 6) {
                Text("Продуваю…").font(.headline)
                ProgressView(value: progress).frame(width: 200)
                if let cd = flow.series.last?.y {
                    Text("Cd сейчас \(Self.number(cd))").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            .hudCard()
        case .failed(let message):
            Text("Не получилось: \(message)").foregroundStyle(.red).hudCard()
        case .finished:
            if let result = flow.result { ResultCard(result: result).hudCard() }
        }
    }

    static func number(_ value: Double) -> String {
        UnitFormatter(lang: .ru).string(Quantity(si: value, dimension: CrucibleCore.Dimension.dimensionless), in: "1", digits: 3)
    }
}

/// Cd of the live flow and whether it has settled since the last edit.
private struct LiveCard: View {
    let status: LiveTunnel.Status?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Живой поток", systemImage: "wind.circle.fill").font(.headline)
            if let cd = status?.cd {
                Text("Cd \(FlowHUD.number(cd))").font(.title3.monospacedDigit())
                Text(status?.settled == true ? "установилось" : "устанавливается…")
                    .font(.caption).foregroundStyle(status?.settled == true ? Color.green : Color.orange)
            } else {
                Text("разгоняю поток…").font(.caption).foregroundStyle(.secondary)
            }
            SpeedLegend()
        }
    }
}

private struct ResultCard: View {
    let result: RunResult
    private let formatter = UnitFormatter(lang: .ru)

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let cd = result.metrics["cd"] {
                Text("Cd \(number(cd.value)) ± \(number(cd.uncertainty ?? 0))").font(.title3.monospacedDigit())
            }
            row("Сопротивление", "drag", .force)
            row("Подъёмная сила", "lift", .force)
            row("Лобовая площадь", "frontalArea", .area)
            if let cells = result.metrics["cells"], let speed = result.metrics["throughput"] {
                Text("\(number(cells.value / 1e6)) млн ячеек · \(number(speed.value / 1000)) млрд обновлений/с")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SpeedLegend()
        }
    }

    @ViewBuilder private func row(_ title: String, _ key: String, _ dimension: CrucibleCore.Dimension) -> some View {
        if let value = result.metrics[key] {
            Text("\(title): \(formatter.string(Quantity(si: value.value, dimension: dimension), in: value.unit, digits: 3))")
                .monospacedDigit()
        }
    }

    private func number(_ value: Double) -> String {
        formatter.string(Quantity(si: value, dimension: CrucibleCore.Dimension.dimensionless), in: "1", digits: 3)
    }
}

/// The colour scale of the slice and the streamlines.
private struct SpeedLegend: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            LinearGradient(
                colors: (0...10).map { i in
                    let c = Colormap.viridis(Float(i) / 10)
                    return Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z))
                },
                startPoint: .leading, endPoint: .trailing
            )
            .frame(width: 200, height: 8)
            .clipShape(.rect(cornerRadius: 2))
            HStack {
                Text("0")
                Spacer()
                Text("скорость / набегающий поток")
                Spacer()
                Text("1,5")
            }
            .font(.caption2).foregroundStyle(.secondary).frame(width: 200)
        }
        .padding(.top, 4)
    }
}

extension View {
    fileprivate func hudCard() -> some View {
        padding(10).background(.thinMaterial, in: .rect(cornerRadius: 10))
    }
}
