import AppKit
import CrucibleCore
import CrucibleGeometry
import SwiftUI

/// The owner's saved parts and the built-in presets: save the selected part, insert any of them.
struct LibraryPanel: View {
    let store: ProjectStore
    let selection: ComponentID?
    /// Inserts a command made for the given parent and selects the new root.
    let onInsert: (_ make: (ComponentID?, ModelGraph) -> (Command, ComponentID)) -> Void
    let onClose: () -> Void

    @State private var parts: [PartFile] = []
    @State private var name = ""
    @State private var message: String?
    private let library = PartLibrary(folder: PartLibrary.standardFolder)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Библиотека деталей").font(.title3.bold())
            List {
                Section("Мои детали") {
                    if parts.isEmpty {
                        Text("Пока пусто: соберите деталь и сохраните её ниже.").foregroundStyle(.secondary)
                    }
                    ForEach(parts, id: \.name) { part in
                        row(part.name, detail: "\(part.components.count) узл.") {
                            onInsert { parent, graph in PartLibrary.insertion(part, under: parent, into: graph) }
                        }
                    }
                }
                Section("Заготовки") {
                    ForEach(ShapePresets.all) { preset in
                        row(preset.title, detail: preset.source) { onInsert { preset.make($0, $1) } }
                    }
                }
            }
            .frame(minHeight: 320)
            HStack {
                TextField("Имя детали", text: $name).textFieldStyle(.roundedBorder)
                Button("Сохранить выбранное", action: save)
                    .disabled(selection == nil || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button("Показать папку в Finder") { NSWorkspace.shared.activateFileViewerSelecting([library.folder]) }
                Spacer()
                Button("Закрыть", action: onClose).keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: 520)
        .onAppear(perform: reload)
    }

    private func row(_ title: String, detail: String, insert: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Button("Вставить", action: insert)
        }
    }

    private func reload() {
        do {
            parts = try library.list()
        } catch {
            message = "Не прочитал библиотеку: \(error.localizedDescription)"
        }
    }

    private func save() {
        guard let selection else { return }
        do {
            let part = try PartFile(selection, of: store.graph, name: name.trimmingCharacters(in: .whitespaces), registry: store.registry)
            let url = try library.save(part)
            message = "Сохранено: \(url.lastPathComponent)"
            name = ""
            reload()
        } catch {
            message = "Не сохранилось: \(error.localizedDescription)"
        }
    }
}
