import CrucibleCore
import SwiftUI

/// The ruler over the 3D view: a switch, and once it is on, what to click next or what was measured.
struct RulerControl: View {
    @Bindable var tools: ViewportTools

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { tools.ruler != nil }, set: { _ in tools.toggleRuler() })) {
                Label("Линейка", systemImage: "ruler")
            }
            .toggleStyle(.button)
            .help("Измерить расстояние между двумя точками на детали или на срезе")
            if let ruler = tools.ruler {
                Text(Self.text(for: ruler))
                    .font(.caption.monospacedDigit())
                    .textSelection(.enabled)
                if !ruler.points.isEmpty {
                    Button("Измерить заново", systemImage: "arrow.counterclockwise") { tools.restartRuler() }
                        .labelStyle(.iconOnly)
                        .help("Убрать точки")
                }
            }
        }
        .controlSize(.small)
        .padding(8)
        .background(.thinMaterial, in: .rect(cornerRadius: 10))
    }

    /// What to do next, or the distance and its parts along x, y and z; lengths are kept to a hundredth of a millimetre, which is
    /// finer than the picture can be told apart.
    static func text(for ruler: Ruler) -> String {
        guard let delta = ruler.delta, let distance = ruler.distance else {
            return ruler.points.isEmpty ? "Нажмите на первую точку" : "Нажмите на вторую точку"
        }
        func millimetres(_ metres: Double) -> String {
            let rounded = (metres * 1e5).rounded() / 1e5
            return UnitFormatter(lang: .ru).value(Quantity(si: rounded, dimension: CrucibleCore.Dimension.length), in: "mm", digits: 4)
        }
        return "\(millimetres(distance)) мм  ·  Δx \(millimetres(delta.x))  Δy \(millimetres(delta.y))  Δz \(millimetres(delta.z))"
    }
}
