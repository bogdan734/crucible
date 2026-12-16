import AppKit
import CrucibleWorld
import SwiftUI

/// Where the elevation tiles of the world view are kept, and which of them are there.
public struct WorldSettings: View {
    @AppStorage(WorldModeModel.folderKey) private var folder = ""

    public init() {}

    public var body: some View {
        Form {
            Section("Рельеф для режима «Мир»") {
                TextField("Папка с тайлами", text: $folder, prompt: Text(WorldModeModel.defaultFolder.path))
                HStack {
                    Button("Выбрать…", action: choose)
                    Button("Показать в Finder") { NSWorkspace.shared.activateFileViewerSelecting([WorldModeModel.folder]) }
                        .disabled(!FileManager.default.fileExists(atPath: WorldModeModel.folder.path))
                }
                Text(Self.summary(of: WorldTerrain.corners(in: WorldModeModel.folder)))
                    .font(.caption).foregroundStyle(.secondary)
                Text("Тайлы Copernicus DEM GLO-30 по одному градусу, файлы вида Copernicus_DSM_COG_10_N50_00_E030_00_DEM.tif; их кладут в папку руками. Без тайла режим показывает Землю и небо без рельефа.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    /// Which tiles the folder holds, in words.
    static func summary(of corners: [(latitude: Int, longitude: Int)]) -> String {
        guard !corners.isEmpty else { return "В папке нет тайлов" }
        return "Тайлов в папке: \(corners.count) (\(corners.map { WorldTerrain.label(latitude: $0.latitude, longitude: $0.longitude) }.joined(separator: ", ")))"
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.directoryURL = WorldModeModel.folder
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}
