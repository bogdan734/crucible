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

    /// How far a run's numbers hold, by what each way of running measured against tunnels (as the chat's `run` says it).
    static func trust(_ fidelity: Fidelity) -> String {
        fidelity == .reference
            ? "OpenFOAM (k-ω SST): NACA 0012 при 10° — в 2 % от опыта, тело Ахмеда — на 10 % выше при 25° и на 19 % при полном отрыве (35°). "
                + "Тепло: нагретый шар при Re 100 — в 0,4 % от опыта Yuge; в турбулентном потоке, с тонкими ячейками у стенки, "
                + "−3 % от опытов при Re 10 000 и +7 % при 50 000."
            : "Черновик решётки: при отрыве потока Cd в 2–3 раза выше опыта (тело Ахмеда 0,67–0,71 против 0,29). Числа для дела — «Эталон (OpenFOAM)»."
    }

    /// An OpenFOAM run's mesh, the residuals its solver ended with and its time; nil for a lattice run.
    static func solved(_ result: RunResult) -> String? {
        guard let cells = result.metrics["cells"], let p = result.metrics["residualP"], let u = result.metrics["residualU"],
            let seconds = result.metrics["seconds"]
        else { return nil }
        return String(format: "%.0f тыс. ячеек · остатки p %.1e, U %.1e · %.0f с", cells.value / 1000, p.value, u.value, seconds.value)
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
            row("Тепло в поток", "heat", .power)
            row("Горячее всего", "hottest", .temperature)
            row("Тепловое сопротивление", "thermalResistance", .thermalResistance)
            if let cells = result.metrics["cells"], let speed = result.metrics["throughput"] {
                Text("\(number(cells.value / 1e6)) млн ячеек · \(number(speed.value / 1000)) млрд обновлений/с")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let solved = FlowHUD.solved(result) { Text(solved).font(.caption).foregroundStyle(.secondary) }
            if result.metrics["fansLeftOut"] != nil {
                Text("Вентиляторы не учтены: их считает только точность «эталон»").font(.caption).foregroundStyle(.orange)
            }
            Text(FlowHUD.trust(result.fidelity)).font(.caption).foregroundStyle(.secondary).frame(maxWidth: 280, alignment: .leading)
            // An OpenFOAM run has no picture of the flow to read the colours off.
            if result.fidelity != .reference { SpeedLegend() }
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
