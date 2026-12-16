import SwiftUI

/// The world view over the 3D view: a switch, and once it is on, where to look from and how the ground was read.
struct WorldModeControl: View {
    @Bindable var world: WorldModeModel

    var body: some View {
        HStack(spacing: 10) {
            Toggle(isOn: $world.isOn) {
                Label("Мир", systemImage: "globe.europe.africa")
            }
            .toggleStyle(.button)
            .help("Показать место проекта: рельеф вокруг него, небо и Землю издалека")
            if world.isOn {
                Picker("Камера", selection: Binding(get: { world.camera.mode }, set: { world.select($0) })) {
                    ForEach(WorldCamera.Mode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                Text(Self.text(for: world.status))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                if case .noGround = world.status {
                    Button("Прочитать заново", systemImage: "arrow.clockwise") { Task { await world.reload() } }
                        .labelStyle(.iconOnly)
                        .help("Читать рельеф снова, когда тайлы положены в папку")
                }
            }
        }
        .controlSize(.small)
        .padding(8)
        .background(.thinMaterial, in: .rect(cornerRadius: 10))
    }

    static func text(for status: WorldModeModel.Status) -> String {
        switch status {
        case .noPlace: "В проекте нет места в мире"
        case .loading: "Читаю рельеф…"
        case .ready: "Рельеф Copernicus DEM, 30 м"
        case .noGround(let why): "\(why). Показаны Земля и небо"
        }
    }
}
