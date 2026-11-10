import CrucibleCore
import CrucibleGeometry
import SwiftUI

/// The exploded view over the 3D view: a switch, and once it is on the axis the parts go apart along and how far.
struct ExplodeControl: View {
    @Bindable var tools: ViewportTools
    /// The group the switch would take now; nil when nothing selected can be pulled apart.
    let group: ComponentID?

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: Binding(get: { tools.explosion != nil }, set: { _ in tools.toggleExplosion(of: group) })) {
                Label("Разнести", systemImage: "arrow.up.left.and.arrow.down.right")
            }
            .toggleStyle(.button)
            .disabled(tools.explosion == nil && group == nil)
            .help("Растянуть группу вдоль оси, чтобы было видно, как она собрана: выберите группу или деталь в ней")
            if let explosion = tools.explosion {
                Picker("Ось разноса", selection: Binding(get: { explosion.axis }, set: { tools.explosion?.axis = $0 })) {
                    ForEach(WorldAxis.allCases, id: \.self) { Text($0.letter).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Slider(value: Binding(get: { explosion.factor }, set: { tools.explosion?.factor = $0 }), in: 0...Self.farthest)
                    .frame(width: 160)
                Text("\(Int((explosion.factor * 100).rounded())) %")
                    .font(.caption.monospacedDigit())
                    .frame(width: 44, alignment: .trailing)
            }
        }
        .controlSize(.small)
        .padding(8)
        .background(.thinMaterial, in: .rect(cornerRadius: 10))
    }

    /// 1.5 puts a part 2.5 times as far from the middle as it was.
    static let farthest = 1.5
}
